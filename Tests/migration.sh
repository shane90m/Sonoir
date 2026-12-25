set -eu
swiftc -O -module-cache-path build/cache Tests/Migration.swift SoundMax/Audio/Recording.swift -o build/migration
build/migration
