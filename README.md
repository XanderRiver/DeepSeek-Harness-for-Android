# DeepSeek Harness for Android

把 **DeepSeek Harness（DSH）** 装进安卓手机，并用两个原生 App 全程图形化管理：一个负责安装/卸载，一个负责启停与内置浏览器使用。

面向 **已 root**（KernelSU / Magisk / APatch）的 arm64 设备，Termux 环境下运行 DSH 本体，完全跑在本机，不依赖电脑。

---

## 包含什么

| APK | 包名 | 作用 |
|---|---|---|
| `DSH-Installer-1.0.apk` | `com.dsh.installer` | 一键安装 / 卸载。自动装 Node.js、npm、DSH 本体与全部依赖，写好权限策略、控制服务和开机自启 |
| `DSH-Launcher-1.0.apk` | `com.dsh.launcher` | 图形化启动器：启动 / 停止 / 打开界面 / 复制链接，界面自带 WebView |

两个包独立共存，互不覆盖。

## 前提

- Android 8.0+（minSdk 26），arm64-v8a
- **已 root**：KernelSU / Magisk / APatch 任一
- 已安装 [Termux](https://f-droid.org/packages/com.termux/)（F-Droid 版，且**打开过一次**完成初始化）
- 能访问 npm registry

> 注意：DSH 的模型请求走本机网络。实测 Termux 用户 uid 在 root 调起的进程里无法建 socket（netd BPF 拦截），所以 DSH 本体由 root 身份运行，App 通过本地回环端口驱动它。

## 安装

1. 安装两个 APK。
2. 打开 **DSH 安装器**，首次会提示「未获得 root 权限」。点那行红字跳到 KernelSU，给 `DSH 安装器` 授予 root。
3. **从最近任务里划掉安装器，再重新打开**（KernelSU 的 mount namespace 只在进程启动时挂载 `su`）。
4. 界面变成「安装」按钮 → 点击 → **两次确认** → 开始安装。
5. 装完自动启动，界面显示「已安装 · v0.2.2-rc.5 / root 权限正常」。

首次安装约 5–10 分钟（取决网络），期间保持屏幕常亮。

## 使用

打开 **DSH** 启动器：

- **启动** / **停止**：控制后台 DSH web 服务（默认 `127.0.0.1:63615`）
- **打开界面**：内置 WebView 直接进入对话页，支持登录弹窗
- **复制链接**：把带 token 的地址复制出来，粘到别的浏览器

卸载走安装器里的「卸载」，同样两次确认。卸载会清掉 DSH 本体、配置、会话、工作区，**但保留 Termux 里的 Node.js 等运行环境**，重装时可直接复用。

## 目录结构

```
apk/
  AndroidManifest.xml          启动器清单
  installer-manifest.xml       安装器清单
  res/                         自适应图标（鲸鱼）
  src/com/dsh/launcher/        MainActivity / WebActivity / Tasks
  src/com/dsh/installer/       InstallerActivity / Tasks2
installer/assets/
  dsh-install.sh               完整安装流程（root 执行）
  dsh-uninstall.sh             卸载与残留校验
device-scripts/                调试用的设备侧脚本（部署到 /data/local/tmp）
tools/
  extract-exe-icon.ps1         从 Windows 版 DSH 的 exe 里抠图标
  gen-icons.ps1                生成各密度 mipmap
  icon/                        图标源文件
keystore/debug.keystore        签名（debug key，口令 android）
dist/                          构建产物
build.ps1                      构建脚本
```

## 从源码构建

不需要 Gradle、不需要 Android Studio，只要有 JDK + Android build-tools：

```powershell
$env:ANDROID_BUILD_TOOLS = "$env:LOCALAPPDATA\Android\Sdk\build-tools\34.0.0"
$env:ANDROID_JAR         = "$env:LOCALAPPDATA\Android\Sdk\platforms\android-34\android.jar"
$env:JAVA_HOME           = "C:\Program Files\Java\jdk-21.0.11"
pwsh -File .\build.ps1
```

产物落在 `dist/`。脚本会依次跑 `aapt2 compile → aapt2 link → javac → d8 → zipalign → apksigner`。

改图标：把 256×256 PNG 放到 `tools/icon/exe/exe-256x256.png`，跑 `tools\gen-icons.ps1`。

## 技术要点（踩过的坑）

这些是让 DSH 在 arm64 安卓上跑起来的关键，源码里都有对应处理：

1. **`process.platform === 'android'`**
   Termux 的 Node 是 `--dest-os=android` 编译的，`platform` 不是 `linux`。DSH 的原生模块按 `linux-arm64-gnu` 找 binding，直接找不到 → 安装器把 `node-addon-require-builtin` patch 成纯 JS，并用 `node --expose-internals` 启动。

2. **`flock is not supported on android-arm64`**
   `node-addon-system/lib/flock.js` 只认 linux/darwin，安卓直接抛异常，导致每次写会话文件都失败（表现为对话页报错、换模型也没用）。安装器把它 patch 成 no-op。

3. **KernelSU 的 `su` 不在 app 的 mount namespace 里**
   即使已在 KernelSU 里授权，普通 app 的 namespace 里也没有 `/system/bin/su`（`execve` 返回 ENOENT）。必须 `su -M -c` 进 master namespace 才看得到。安装器所有 root 调用都走 `-M`。

4. **完全权限**
   安装时写入 `~/.dsh/profiles/web/cordis.patch.yml`，把 `sandbox-policy.mode` 硬编码成 `danger-full-access`、`approval.policy` 设为 `never`，不依赖环境变量。

5. **Termux 的 apt 拒绝 root**
   `apt` / `pkg` 在 root 下直接退出，所以安装器用 `dpkg` + 手动下载 `.deb`，并按索引里的 Version 判断是否真的需要升级（libc++ 27c → 30 这类升级不做就会 `cannot locate symbol`）。

## 版本记录

**1.0** — 启动器版本号统一为 1.0（versionCode 5）；首次公开发布。

## 许可

MIT
