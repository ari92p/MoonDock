cask "moondock" do
  version "0.0.0"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"

  url "https://github.com/ari92p/MoonDock/releases/download/v#{version}/MoonDock-#{version}.zip"
  name "MoonDock"
  desc "Menu bar companion for Moonlight game streaming"
  homepage "https://github.com/ari92p/MoonDock"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on arch: :arm64
  depends_on cask: "moonlight"
  depends_on macos: :ventura

  app "MoonDock.app"

  # The app is signed with the project's own certificate but not notarized,
  # so Gatekeeper would block it until the user clicks "Open Anyway".
  postflight_steps do
    run "/usr/bin/xattr",
        args:           ["-dr", "com.apple.quarantine", "{{appdir}}/MoonDock.app"],
        writable_paths: "MoonDock.app",
        writable_base:  :appdir
  end

  uninstall quit: "de.mlemors.Moonlight4K"

  zap trash: "~/Library/Preferences/de.mlemors.Moonlight4K.plist"
end
