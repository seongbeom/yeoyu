class Yeoyu < Formula
  desc "Monitor AI coding agents and manage build load on macOS"
  homepage "https://seongbeom.github.io/yeoyu/"
  url "https://github.com/seongbeom/yeoyu/releases/download/v2.18.0/yeoyu-2.18.0.tar.gz"
  version "2.18.0"
  sha256 "ea90dba141f28199d060f1c3444a18d6f3dd0fe0f55c675e7d5254dfb9e5e65b"
  license "MIT"

  depends_on xcode: ["15.0", :build]
  depends_on macos: :ventura

  def install
    ENV["YEOYU_BUILD_JOBS"] = "1"
    system "./build.sh", "--homebrew"
    prefix.install "dist/Yeoyu/Yeoyu.app"
    bin.install_symlink prefix/"Yeoyu.app/Contents/MacOS/orm" => "yeoyu"
    doc.install "Packaging/OPEN-SOURCE.txt"
  end

  def caveats
    <<~EOS
      Open the menu bar app with: open "$(brew --prefix yeoyu)/Yeoyu.app"
      For a newer release run: brew update && brew upgrade seongbeom/yeoyu/yeoyu
    EOS
  end

  test do
    assert_match "codex", shell_output("#{bin}/yeoyu connect status")
  end
end
