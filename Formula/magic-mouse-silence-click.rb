class MagicMouseSilenceClick < Formula
  desc "Tap-to-click for Apple Magic Mouse respecting Secondary Click and gestures"
  homepage "https://github.com/sanghyun1128/magic-mouse-silence-click"
  url "https://github.com/sanghyun1128/magic-mouse-silence-click/archive/refs/tags/v0.1.2.tar.gz"
  version "0.1.2"
  sha256 "34d8d2d0498443329a3bc2ca28eba73b4337a6b08a9e0c838b42afd2d997f116"
  license "MIT"
  head "https://github.com/sanghyun1128/magic-mouse-silence-click.git", branch: "main"

  depends_on :macos

  def install
    ENV["CLANG_MODULE_CACHE_PATH"] = buildpath/"clang-module-cache"
    system "swift", "build", "--disable-sandbox", "-c", "release"

    bin_path = buildpath/".build/release/magic-mouse-silence-click"
    app_bundle = prefix/"MagicMouseSilenceClick.app"
    (app_bundle/"Contents/MacOS").mkpath
    (app_bundle/"Contents/Resources").mkpath

    cp "Resources/Info.plist", app_bundle/"Contents/Info.plist"
    cp "Resources/AppIcon.icns", app_bundle/"Contents/Resources/AppIcon.icns" if (buildpath/"Resources/AppIcon.icns").exist?
    cp bin_path, app_bundle/"Contents/MacOS/magic-mouse-silence-click"
    (app_bundle/"Contents/PkgInfo").write("APPL????")

    system "/usr/bin/codesign", "--force", "--deep", "--sign", "-",
           "--identifier", "io.github.sanghyun1128.magic-mouse-silence-click", app_bundle

    bin.install_symlink app_bundle/"Contents/MacOS/magic-mouse-silence-click"
  end

  service do
    run [opt_prefix/"MagicMouseSilenceClick.app/Contents/MacOS/magic-mouse-silence-click"]
    keep_alive true
    process_type :interactive
    log_path var/"log/magic-mouse-silence-click.log"
    error_log_path var/"log/magic-mouse-silence-click.log"
  end

  def caveats
    <<~EOS
      처음 실행 시 macOS '손쉬운 사용(Accessibility)' 권한 허용이 1회 필요합니다:
        시스템 설정 > 개인정보 보호 및 보안 > 손쉬운 사용 > Magic Mouse Silence Click 켜기

      백그라운드(메뉴바) 자동 시작:
        brew services start magic-mouse-silence-click
    EOS
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/magic-mouse-silence-click --version")
  end
end
