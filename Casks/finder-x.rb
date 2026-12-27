cask "finder-x" do
  version "0.7.0"
  sha256 "c3e0db5ccbea43dcc356553458430fd49532283265e81400bdaa9c3c1ec6d5ac"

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
