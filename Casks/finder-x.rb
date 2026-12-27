cask "finder-x" do
  version "0.7.1"
  sha256 "6e357dca0c74aaac50b95d422b362b5dbc0869fe55c92b3743085e71ab5c3e04"

  url "https://github.com/yhy0/FinderX/releases/download/v#{version}/Finder-X-v#{version}-macOS-universal.dmg"
  name "Finder X"
  desc "Native multi-pane file manager and workspace utilities for macOS"
  homepage "https://github.com/yhy0/FinderX"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: :ventura

  app "Finder X.app"

  uninstall quit: "com.local.FinderX"

  # The Application Support directory contains clipboard history, shelf
  # material and user-created data. Even zap intentionally preserves it.
  zap trash: [
    "~/Library/Caches/com.local.FinderX",
    "~/Library/Logs/FinderX",
    "~/Library/Preferences/com.local.FinderX.plist",
  ]
end
