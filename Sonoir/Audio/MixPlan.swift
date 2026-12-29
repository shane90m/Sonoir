import Foundation

// Names identify the user's endpoint, not a claim that each has been measured.
// Bounds are product policy for automatic boosts in dB. Never raise hardware volume.
struct ListeningSystem: Equatable {
    enum Family:String {
        case internalSpeaker="Built-in speakers", compact="Compact speakers", monitor="Studio monitors"
        case headphones="Headphones", adaptive="Headphones with internal DSP", unknown="Unknown / display"
        case mr4="MR4", mr5="MR5"
    }
    let label:String
    let family:Family
    static let groups:[(String,[String],Family)] = [
        ("General",["Built-in speakers"],.internalSpeaker),
        ("General",["External speakers","Studio monitors"],.monitor),
        ("General",["Headphones"],.headphones),
        ("General",["Unknown / display"],.unknown),
        ("Edifier",["Edifier MR4"],.mr4),("Edifier",["Edifier MR5"],.mr5),
        ("Desktop",["Bose Companion 3","Edifier MR3","Edifier R1280 series","Audioengine A2+","iLoud Micro Monitor"],.compact),
        ("Studio",["Yamaha HS5","Yamaha HS7","Yamaha HS8","KRK Rokit 5","KRK Rokit 7","KRK Rokit 8","ADAM T5V","ADAM T7V","ADAM T8V","JBL 305P MkII","JBL 306P MkII","JBL 308P MkII","Kali LP-6","Kali LP-8","Genelec 8010A","Genelec 8020D","Genelec 8030C"],.monitor),
        ("Wireless",["AirPods Pro 3","AirPods Pro 2","AirPods Pro","AirPods Max","AirPods","Sony WH-1000XM6","Sony WH-1000XM5","Sony WH-1000XM4","Bose QuietComfort","Beats"],.adaptive),
        ("Headphones",["Beyerdynamic DT 770 Pro","Beyerdynamic DT 880 Pro","Beyerdynamic DT 990 Pro","Sennheiser HD 600","Sennheiser HD 650","Sennheiser HD 660S","Audio-Technica ATH-M50x","Sony MDR-7506"],.headphones)
    ]
    static let library = groups.flatMap { group in group.1.map {ListeningSystem(label:$0,family:group.2)} }
    static let choices = ["Automatic"] + library.map { $0.label }
    static func selection(_ uid:String?, legacyMR4:Bool, defaults:UserDefaults = .standard)->String {
        guard let id=uid else {return "Automatic"}
        if let chosen=defaults.string(forKey:"sonoir167_device_"+id), choices.contains(chosen) {return chosen}
        if legacyMR4 {return "Edifier MR4"}
        if let old=defaults.string(forKey:"sm164_equipment_"+id), choices.contains(old) {return old}
        return "Automatic"
    }
    static func resolve(_ choice:String, name:String)->Self {
        if let exact=library.first(where:{$0.label==choice}) {return exact}
        let n=name.lowercased()
        if let exact=library.first(where:{$0.label.lowercased()==n}) {return exact}
        if n.contains("airpods") {
            return Self(label:n.contains("pro") ? "AirPods Pro" : n.contains("max") ? "AirPods Max":"AirPods",family:.adaptive)
        }
        if n.contains("headphone") {return Self(label:"Headphones",family:.headphones)}
        if n.contains("speakers") && (n.contains("macbook") || n.contains("mac mini") || n.contains("imac") || n.contains("built-in")) {
            return Self(label:"Built-in speakers",family:.internalSpeaker)
        }
        // A USB interface or a display does not identify the speakers on its analogue output.
        return Self(label:"Unknown / display",family:.unknown)
    }
    var caps:[Float] {
        switch family {
        case .internalSpeaker: return [0,0,0.75]
        case .compact: return [0,1.75,2.25]
        case .mr4: return [0,3.5,3]
        case .mr5: return [0.75,4,3]
        case .monitor: return [0,2.5,2.5]
        case .adaptive: return [0,1,1.25]
        case .headphones: return [0,1.5,2]
        case .unknown: return [0,1.5,2.25]
        }
    }
    var detail:String {
        if label == "Bose Companion 3" {return "2.1 desktop speakers · shared boost limits. Keep the bass module setting steady when comparing."}
        if family == .mr4 {return "MR4 correction with limited bass boost."}
        if family == .mr5 {return "MR5 adapts 32 Hz to each recording with Depth and warmth enabled."}
        if family == .unknown {return "Choose what you hear through this connection. Until then, boosts stay conservative."}
        return family.rawValue+" · shared boost limits, no model-specific correction."
    }
}

// The analyser supplies recent pre-EQ power. Only reduce existing boosts.
// A hot passage must persist over successive measurements to build attenuation.
struct BassGuard {
    private(set) var trim:[Float]=[0,0,0]
    private(set) var share:Float=0
    private(set) var punchTrim:Float=0
    mutating func updatePunch(_ detected:Bool) {
        punchTrim=detected ? min(1.5,punchTrim+0.5) : max(0,punchTrim-0.25)
    }
    mutating func update(_ power:[Double], stressed:Double, active:Bool) {
        guard power.count==10 else {return}
        let total=power.reduce(0,+)
        let live=active && total>0 && total.isFinite
        share=live ? Float(power.prefix(3).reduce(0,+)/total) : 0
        for i in 0..<3 {
            let part:Float=live ? Float(power[i]/total) : 0
            let weight=min(1,max(0,(part-0.12)/0.4))
            let density=min(1,max(0,(share-0.42)/0.38))
            let demand=weight*(density*1.5 + (stressed>0.02 ? 1.25:0))
            trim[i]+=min(0.5,max(-0.25,demand-trim[i]))
        }
    }
}


// Only the result is persisted. Track identifiers stay in this three-song session.
struct BassTrial {
    let key:String
    private(set) var tracks=Set<String>()
    private(set) var reducedVotes=0
    private(set) var reducedFirst=Bool.random()
    private(set) var heard=Set<String>()
    var complete:Bool {tracks.count==3}
    var reduce:Bool {complete && reducedVotes>=2}
    func mode(_ letter:String)->String {
        (letter=="A") == reducedFirst ? "No 64 boost" : "Processed"
    }
    mutating func heardVersion(_ letter:String) {heard.insert(letter)}
    mutating func restartPair() {heard.removeAll();reducedFirst=Bool.random()}
    mutating func vote(_ answer:String,track:String)->Bool {
        guard !complete,heard==["A","B"],["A","B","Tie"].contains(answer),
              !track.isEmpty,tracks.insert(track).inserted else {return false}
        if answer != "Tie" && mode(answer)=="No 64 boost" {reducedVotes+=1}
        restartPair()
        return true
    }
}

// Estimate power change for an A/B comparison using the peaking filter
// response at the centres of the 64 logarithmic analysis bins.
struct ListeningComparison {
    let processed:Float
    let flat:Float
    let withoutBoost:Float
    init?(bands:[Float],power:[Double],rate:Double) {
        let total=power.reduce(0,+)
        guard power.count==64, bands.count==10,total.isFinite,total>0,rate>=44100 else {return nil}
        let hz:[Double]=[32,64,125,250,500,1000,2000,4000,8000,16000]
        var output=0.0, reduced=0.0
        for i in power.indices where power[i]>0 {
            let w=2*Double.pi*20*pow(2,(Double(i)+0.5)/6.4)/rate
            var energy=power[i], boost=1.0
            for j in hz.indices {
                let c=2*Double.pi*hz[j]/rate
                let x=pow(cos(w)-cos(c),2), y=pow(sin(c)*sin(w)/2.8,2)
                let gain=pow(10,Double(bands[j])/20)
                let response=(x+y*gain)/(x+y/gain)
                energy *= response
                if j==1 && bands[j]>0 { boost=response }
            }
            output+=energy
            reduced+=energy/boost
        }
        guard output.isFinite, reduced.isFinite, output>0, reduced>0 else {return nil}
        // Match all three branches down to the quietest estimated power.
        let target=min(total,output,reduced)
        processed=Float(sqrt(target/output))
        flat=Float(sqrt(target/total))
        withoutBoost=Float(sqrt(target/reduced))
    }

    func render(_ snapshot:MixPlan, mode:String, ceiling:Float)->MixPlan {
        var plan=snapshot
        plan.gain=min(snapshot.gain,ceiling)
        switch mode {
        case "Flat":
            plan.transientReduction=0
            plan.bands=Array(repeating:0,count:10)
            plan.gain *= flat
        case "No 64 boost":
            plan.removeDepthBoost()
            plan.gain *= withoutBoost
        default:
            plan.gain *= processed
        }
        return plan
    }
}



// One output plan. No changes to the curve, fingerprint or speaker's hardware level.
struct MixPlan {
    var bands:[Float]
    var gain:Float
    var reserve:Float = 0
    var match:Float = 0
    var transientReduction:Float = 0
    mutating func removeDepthBoost() {
        transientReduction=0
        bands[1]=min(0,bands[1])
    }
    static func make(_ base:[Float], volume:Float, listeningLevel:Float?=nil, rate:Double, speaker:Bool,
                     compensate:Bool, match:Float, protect:Bool, endpoint:ListeningSystem?=nil,
                     bassTrim:[Float]=[0,0,0], punchTrim:Float=0) -> MixPlan {
        var b=base
        // Gentle ten-band approximation for MR4, deliberately omit sub-bass lift.
        // Based on measurements.spinorama.org/speakers/Edifier%20MR4/ASR/index_asr_eq.html
        if speaker {
            let offset:[Float]=[0,0,-0.3,0,-0.5,0,0,0.7,0,-1.2]
            for i in b.indices { b[i]+=offset[i] }
            b[0]=min(b[0],0)
        }
        if compensate {
            // Slider position is an attenuation proxy, not a calibrated SPL reading.
            let amount=min(1,max(0,-20*log10(max(listeningLevel ?? volume,0.001))/22))
            let shape:[Float]=[0,1.6,1,0.4,0,0,0,0,0.4,0.6]
            for i in b.indices {
                let remaining=max(0,(i<4 ? Float(5) : 3)-b[i])
                b[i]+=min(remaining,shape[i]*amount)
            }
        }
        b=b.map {min(12,max(-12,$0))}
        // Reserve is calculated from the final response, including the endpoint limits.
        if let endpoint {
            let caps=endpoint.caps
            for i in 0..<3 where b[i]>0 {
                // The recording already scales 32 Hz to its small output limit.
                if i==0 { b[i]=min(b[i],caps[i]); continue }
                let knee=caps[i]*0.7
                // Keep small corrections intact. Compress the remaining 0...5 dB
                // range instead of flattening many recordings at the same cap.
                if b[i]>knee {
                    let progress=min(1,(b[i]-knee)/(5-knee))
                    b[i]=min(caps[i],knee+(caps[i]-knee)*progress)
                }
            }
        }
        let risk=Float(Headroom.peak(b,rate:rate))+20*log10(max(volume,0.00001))
        let reserve:Float=protect ? min(4,max(0,risk-2)*0.65) : 0
        // Keep the same reserve when the transient guard backs off a boost.
        // Otherwise reducing bass can increase the gain on every other band.
        var transientReduction:Float=0
        if endpoint != nil {
            for i in 0..<3 where b[i]>0 { b[i]=max(0,b[i]-bassTrim[i]) }
            // Preserve cuts and at least 60% of the remaining boost after protection.
            if endpoint?.family == .mr5 && b[1]>0 {
                transientReduction=min(max(0,punchTrim),1.5,b[1]*0.4)
                b[1]-=transientReduction
            }
        }
        // Share attenuation between normalisation and headroom, never stack both.
        let cut=max(reserve,min(4,max(0,match)))
        return MixPlan(bands:b,gain:volume*pow(10,-cut/20),reserve:reserve,match:cut-reserve,transientReduction:transientReduction)
    }
}

// Gated stereo energy estimator on the spectrum queue. Freeze after 40 active seconds.
// This is an approximate track level matcher, not a LUFS meter or a compressor.
struct TrackLevel {
    private var energy=0.0, seconds=0.0
    mutating func add(_ power:Double, seconds span:Double) {
        guard power.isFinite, power>=0.0001, seconds<40, span>0 else {return}
        let length=min(span,40-seconds)
        seconds+=length
        energy+=power*length
    }
    var reduction:Float {
        guard seconds>=11.99 else {return 0}
        return Float(min(4,max(0,10*log10(energy/seconds)+16)))
    }
}
