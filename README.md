# DeepSeek Harness for Android

把 **DeepSeek Harness（DSH）** 装进安卓手机：一个 APK 负责安装、启停、卸载，并自带浏览器界面。

面向 **已 root**（KernelSU / Magisk / APatch）的 arm64 设备。从 2.0 起**不再依赖 Termux**——安装器会下载 Alpine minirootfs 到 `/data/local/dsh`，用 `chroot` 跑起一个真正的 Linux 环境，DSH 完全跑在本机。

---

## 包含什么

| APK | 包名 | 作用 |
|---|---|---|
| `DSH-2.0.apk` | `com.dsh.launcher` | 安装 + 启动器 + 内置 WebView，一个应用全包 |

一个图标，三种状态：

- **未安装** → 居中单个「安装」按钮（两次确认后开始）
- **已安装** → 直接进启动器：启动 / 停止 / 打开界面 / 复制链接
- **卸载** → 启动器底部「卸载 DSH」（同样两次确认）

## 前提

- Android 8.0+（minSdk 26），arm64-v8a
- **已 root**：KernelSU / Magisk / APatch 任一
- 能访问 Alpine 镜像与 npm registry（安装器会自动试 dl-cdn、清华、阿里三个源）

不需要装 Termux。

## 安装

1. 安装 `DSH-2.0.apk`，打开。
2. 首次会提示「未获得 root 权限」。点那行提示跳到 KernelSU / Magisk，给 **DSH** 授予 root。
3. **从最近任务里划掉 DSH，再重新打开**（root 管理器只在进程启动时挂载 `su`）。
4. 界面变成「安装」按钮 → 点击 → **两次确认** → 开始安装。
5. 装完自动启动 web 服务并进入启动器。

首次安装约 5–15 分钟（取决于网速），下载量约 45 MB（rootfs 3.9 MB + nodejs/git/npm 约 40 MB）。期间保持屏幕常亮。

## 使用

启动器页面：

- **启动** / **停止**：控制后台 DSH web 服务（默认 `127.0.0.1:63615`）
- **打开界面**：内置 WebView 直接进对话页，支持登录弹窗
- **复制链接**：把带 token 的地址复制出来，粘到别的浏览器
- **卸载 DSH**：清掉 DSH 本体、配置、会话、工作区、chroot 环境与开机自启

状态卡会显示服务是否在跑、端口、以及当前安装的 DSH 版本。

## 设备上的布局

```
/data/local/dsh/
  rootfs/                  Alpine 3.21 minirootfs（aarch64）
  home/                    bind 到 chroot 的 /root（DSH_HOME、启动脚本、控制服务）
  bin/                     boot.sh / stop.sh / start-control.sh
/data/dsh-workspace/       bind 到 chroot 的 /workspace（工作区）
/data/adb/service.d/50-dsh.sh   开机自启（sleep 25 后拉起控制服务与 web）
```

控制服务是宿主机上的一个小 node 进程，监听 `127.0.0.1:63616`，路由 `/ping` `/status` `/url` `/start` `/stop`，app 通过它驱动 chroot 里的 DSH。

## 目录结构

```
apk/
  AndroidManifest.xml          清单（单 Activity 入口 InstallerActivity）
  res/                         自适应图标（鲸鱼）
  src/com/dsh/launcher/        InstallerActivity / MainActivity / WebActivity / Tasks / Tasks2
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

产物落在 `dist/DSH-2.0.apk`。脚本依次跑 `aapt2 compile → aapt2 link → javac → d8 → zipalign → apksigner`。

改图标：把 256×256 PNG 放到 `tools/icon/exe/exe-256x256.png`，跑 `tools\gen-icons.ps1`。

> 含中文的 `.ps1` 必须存成 **UTF-8 with BOM**，否则 Windows PowerShell 5.1 会按 ANSI 解析并报「意外的标记」。

## 技术要点（踩过的坑）

1. **`process.platform === 'android'`**
   Termux 的 Node 是 `--dest-os=android` 编译的，`platform` 不是 `linux`，DSH 的原生模块按 `linux-arm64-gnu` 找 binding 会失败。2.0 换成 Alpine + 官方 linux-arm64 的 Node，这个问题从根上消失，`node-addon-require-builtin` 与 `flock.js` 都不再需要 patch。

2. **`flock is not supported on android-arm64`**
   只认 linux/darwin 的 `node-addon-system/lib/flock.js` 在 1.0 里必须打 no-op 补丁；2.0 的 `platform` 是 `linux`，无需处理。

3. **KernelSU 的 `su` 不在 app 的 mount namespace 里**
   即使已在管理器里授权，普通 app 的 namespace 里也没有 `/system/bin/su`（`execve` 返回 ENOENT）。必须 `su -M -c` 进 master namespace。安装器所有 root 调用都走 `-M`。

4. **完全权限**
   安装时写入 `~/.dsh/profiles/web/cordis.patch.yml`，把 `sandbox-policy.mode` 硬编码成 `danger-full-access`、`approval.policy` 设为 `never`，不依赖环境变量。

5. **chroot 需要挂 /proc /dev /sys**
   否则 node 起不来。安装器在 `rootfs` 里 bind 挂载这四个点（含 home、workspace），卸载时逐个 `umount`（失败退 `umount -l`）。

6. **DNS**
   chroot 里的 `/etc/resolv.conf` 从 `getprop net.dns1` / `dumpsys connectivity` 抓，兜底 `223.5.5.5`、`119.29.29.29`。

7. **没有 pkill 也能停进程**
   遍历 `/proc/[0-9]*/cmdline` 找 `dsh/lib/bin.js` 与 `control.js` 再 `kill`，不依赖 procps。

## 版本记录

**2.0**（构建完成，实机验证中，尚未发布 Release）
- 安装器与启动器合并成单一 APK（`com.dsh.launcher`），一个图标
- 去掉 Termux 依赖：Alpine minirootfs + chroot，安装/卸载全自动
- 卸载重写：先 umount 再删目录，末尾做残留校验
- 已安装时打开 app 直接进启动器，卸载入口移到启动器底部

**1.0** — 首个公开版本：安装器 + 启动器两个 APK，基于 Termux + dpkg。

## 许可

MIT
