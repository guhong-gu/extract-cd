cask "extract-cd" do
  version "1.12.0"

  on_arm do
    sha256 "07ddf69752353384076a8bb4f066eec8ad5a9a2f9df2a171651eda8c44db3550"
    url "https://github.com/guhong-gu/extract-cd/releases/download/v#{version}/ExtractCD-#{version}-arm64.dmg"
    depends_on macos: :big_sur
  end

  on_intel do
    sha256 "9f5f95807f115bdcf816fc5a7cecbb35a1b9e15999c5853aa36d90e865624dc6"
    url "https://github.com/guhong-gu/extract-cd/releases/download/v#{version}/ExtractCD-#{version}-x86_64.dmg"
    depends_on macos: :el_capitan
  end

  name "Extract CD"
  desc "Native macOS CD ripper and player with Secure mode"
  homepage "https://github.com/guhong-gu/extract-cd"

  app "Extract CD.app"

  postflight_steps do
    run "/usr/bin/xattr",
        args: ["-dr", "com.apple.quarantine", "{{appdir}}/Extract CD.app"],
        must_succeed: true
  end

  zap trash: [
    "~/Library/Caches/com.guhong.extractcd",
    "~/Library/Preferences/com.guhong.extractcd.plist",
    "~/Library/Preferences/com.guhong.extractcd.legacy.plist",
  ]

  caveats <<~EOS
    Extract CD 开源免费，暂未购买 Apple Developer ID 证书做公证。
    本 Cask 在安装后自动移除「Extract CD.app」的 com.apple.quarantine 隔离属性，
    因此安装完成后可直接双击打开，不会弹出「无法验证开发者」。
    如使用「直接访问光驱」或「Secure」抓轨时提示权限不足，
    请在「系统设置 → 隐私与安全性 → 完全磁盘访问权限」中勾选 Extract CD 并重启软件。
  EOS
end
