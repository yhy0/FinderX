cask "finder-x" do
  version "0.7.2"
  sha256 "d0fc572f931083310c62754e394926574887c3ff4191e9e29a7e3f0ddeca180d"

  url "https://finderx.fireline.fun/dl/brew/v#{version}/Finder-X-v#{version}-macOS-universal.dmg"
  name "Finder X"
  desc "Native multi-pane file manager and workspace utilities for macOS"
  homepage "https://github.com/yhy0/FinderX"

  livecheck do
    url "https://github.com/yhy0/FinderX"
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
