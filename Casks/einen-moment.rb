cask "einen-moment" do
  version "1.0.25"
  sha256 :no_check

  # This repository is also the tap. Build the committed sources locally.
  url "file://#{File.expand_path("..", __dir__)}", using: :git, branch: "main"
  name "Einen Moment"
  desc "Switch macOS audio devices from the menu bar and desktop widgets"
  homepage "https://github.com/snark-sr/einen-moment"

  depends_on arch: :arm64
  depends_on macos: :sequoia

  preflight_steps do
    run "/bin/bash", args: ["{{staged_path}}/scripts/build-clt.sh"], writable_paths: ["DerivedData"]
    remove "DerivedData/CLT/cache", recursive: true
  end

  app "DerivedData/CLT/Einen Moment.app"
  generated_script "einen-moment", content: <<~SH
    #!/bin/sh
    exec /usr/bin/open "#{appdir}/Einen Moment.app"
  SH
  binary "einen-moment"

  uninstall quit: "dev.einenmoment.AudioSwitcher"

  caveats <<~EOS
    Open Einen Moment once before adding its desktop widgets.
  EOS
end
