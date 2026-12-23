cask "extract-cd" do
  version "1.12.2"

  on_arm do
    sha256 "c8d578a6c4212c5e915f05d0e8d4df661e4a7f9f9968c08d49f0fa05f49af1aa"
    url "https://github.com/guhong-gu/extract-cd/releases/download/v#{version}/ExtractCD-#{version}-arm64.dmg"
    depends_on macos: :big_sur
  end

  on_intel do
    sha256 "e40c8b3fd12b51efcc5aab84e99f00570ff4149a499b8f715d2f15cae73efe1a"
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
