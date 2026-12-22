class EinenMoment < Formula
  desc "Switch macOS audio devices from the menu bar and desktop widgets"
  # This repository is also the tap. Build the sources from its local Git checkout.
  url "file://#{File.expand_path("..", __dir__)}", using: :git, branch: "main"
  version "1.0.24"
  license "MIT"

  depends_on arch: :arm64
  depends_on macos: :sequoia

  def install
    system "scripts/build-clt.sh"
    libexec.install "DerivedData/CLT/Einen Moment.app"
    (bin/"einen-moment").write <<~SH
      #!/bin/sh
      exec /usr/bin/open "#{opt_libexec}/Einen Moment.app"
    SH
  end

  def caveats
    <<~EOS
      Run einen-moment to open the app and register its desktop widgets.
      Quit and reopen the app after upgrading.
    EOS
  end
end
