#!/bin/zsh
# Prints the Homebrew cask for a published release: ./scripts/make-cask.sh <version> <path to Snowhush.dmg>
set -euo pipefail
version=${1:?usage: make-cask.sh <version> <dmg>}
sha=$(shasum -a 256 "${2:?usage: make-cask.sh <version> <dmg>}" | cut -d' ' -f1)
cat <<CASK
cask "snowhush" do
  version "$version"
  sha256 "$sha"

  url "https://github.com/mbezruchko/Snowhush/releases/download/v#{version}/Snowhush.dmg"
  name "Snowhush"
  desc "Animated weather effects on the desktop"
  homepage "https://snowhush.app/"

  livecheck do
    url "https://github.com/mbezruchko/Snowhush/releases/latest/download/appcast.xml"
    strategy :sparkle, &:short_version
  end

  auto_updates true
  depends_on macos: :monterey

  app "Snowhush.app"

  uninstall quit: "com.mbezruchko.Snowhush"

  zap trash: [
    "~/Library/Caches/com.mbezruchko.Snowhush",
    "~/Library/HTTPStorages/com.mbezruchko.Snowhush",
    "~/Library/HTTPStorages/com.mbezruchko.Snowhush.binarycookies",
    "~/Library/LaunchAgents/com.mbezruchko.Snowhush.plist",
    "~/Library/Preferences/com.mbezruchko.Snowhush.plist",
    "~/Library/WebKit/com.mbezruchko.Snowhush",
  ]
end
CASK
