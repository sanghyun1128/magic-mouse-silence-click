cask "magic-mouse-silence-click" do
  version "0.1.1"
  sha256 "323302f9316eeb8ecb3215cbfe48fb00280bdc76ff64f311b3a134d4801a2ba5"

  url "https://github.com/sanghyun1128/magic-mouse-silence-click/releases/download/v#{version}/MagicMouseSilenceClick-#{version}-macos.zip"
  name "Magic Mouse Silence Click"
  desc "Tap-to-click for Apple Magic Mouse respecting Secondary Click and native gestures"
  homepage "https://github.com/sanghyun1128/magic-mouse-silence-click"

  depends_on macos: ">= :sonoma"

  app "MagicMouseSilenceClick.app"

  postflight do
    system_command "/usr/bin/xattr",
                   args: ["-dr", "com.apple.quarantine", "#{appdir}/MagicMouseSilenceClick.app"],
                   sudo: false
  end

  caveats <<~EOS
    설치 후 앱을 실행하고 최초 1회 '손쉬운 사용(Accessibility)' 권한을 켜 주세요:
      open -a MagicMouseSilenceClick
      시스템 설정 > 개인정보 보호 및 보안 > 손쉬운 사용 > Magic Mouse Silence Click 켜기

    권한을 켜는 즉시 재시작 없이 작동하며, 로그인 시 자동 실행이 기본 활성화됩니다.
  EOS

  zap trash: [
    "~/Library/Preferences/io.github.sanghyun1128.magic-mouse-silence-click.plist",
  ]
end
