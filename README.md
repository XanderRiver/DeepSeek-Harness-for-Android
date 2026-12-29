# DeepSeek Harness for Android

把 **DeepSeek Harness（DSH）** 装进安卓手机：一个 APK 负责安装、启停、卸载，并自带浏览器界面。

面向 **已 root**（KernelSU / Magisk / APatch）的 arm64 设备。从 2.0 起**不再依赖 Termux**——安装器会下载 Ubuntu 24.04 Noble base arm64 rootfs 到 `/data/local/dsh`，用 `chroot` 跑起一个真正的 Linux 环境，DSH 完全跑在本机。

---

## 包含什么

| APK | 包名 | 作用 |
|---|---|---|
| `DSH-2.2.apk` | `com.dsh.launcher` | 安装 + 启动器 + 内置 WebView，一个应用全包；固定安装 DSH `0.4.0-rc.1` |

一个图标，三种状态：

- **未安装** → 安装管理页显示「安装」按钮（两次确认后开始）
- **已安装且为当前版本** → 直接进启动器：启动 / 停止 / 打开界面 / 复制链接
- **已安装旧版** → 打开后进入升级页，两次确认后将 DSH 升级到 APK 固定的版本
- **卸载** → 启动器底部「卸载 DSH」（同样两次确认）

## 前提

- Android 8.0+（minSdk 26），arm64-v8a
- **已 root**：KernelSU / Magisk / APatch 任一
- 能访问 Ubuntu/NodeSource 镜像与 npm registry（优先使用国内 npm 镜像，失败时回退 npm 官方源）

不需要装 Termux。

## 安装

1. 安装 `DSH-2.2.apk`，打开。
2. 首次会提示「未获得 root 权限」。点那行提示跳到 KernelSU / Magisk，给 **DSH** 授予 root。
3. **从最近任务里划掉 DSH，再重新打开**（root 管理器只在进程启动时挂载 `su`）。
4. 界面变成「安装」按钮 → 点击 → **两次确认** → 开始安装。
5. 装完自动启动 web 服务并进入启动器。

首次安装约 5–20 分钟（取决于网速），需要下载 Node.js 24、npm、git 和 DSH 全部依赖，建议预留 1.5 GB 以上可用空间。期间保持屏幕常亮。

APK 本身只携带 rootfs、安装脚本和 pnpm；DSH 本体与运行环境在首次安装或升级时联网下载，不随 APK 离线打包。目标版本固定为 `0.4.0-rc.1`，不使用会随时间漂移的 `@latest`。

### 从 2.1 升级到 2.2

直接覆盖安装 `DSH-2.2.apk`（使用同一签名，不需要先卸载）。打开应用后会识别到已安装的旧版 DSH，自动进入升级页：

1. 点「升级 DSH」，阅读提示后继续并完成第二次确认。
2. 保持联网和屏幕常亮。升级会先暂停 watchdog、控制服务和 Web，再通过 NodeSource 更新到 Node.js 24，安装依赖并校验目标版本。
3. 安装成功后自动重启服务并进入启动器。登录状态、会话、工作区与已有配置保留；未来仍可从启动器底部的「卸载 DSH」进入管理页。

从 2.1 起的版本固定目标版本，不再提供会顺带安装 `@latest` 的「重新安装（修复）」捷径。若检测到较旧的已有安装，管理页会把修复入口切换为升级入口；已是当前版本时修复只刷新服务。升级失败时日志位于 `/data/local/tmp/dsh-install.log`，可重试升级；网络中断期间 DSH 可能暂时不可用。

### 从 1.0 升级

保留 Termux 数据，直接安装当前 APK 并执行安装。1.0 的卸载流程会删除会话和共享工作区，请在升级前保留旧安装。

安装器复用 `/data/dsh-workspace`，迁移工作区登记、历史会话和附件，并保留新版已有的会话与登录配置。曾安装旧版 2.0 的设备可以在管理页点「重新安装（修复）」重跑迁移。迁移失败时，安装界面会显示错误，修复后可以再次执行。

## 使用

启动器页面：

- **启动** / **停止**：控制后台 DSH web 服务（默认 `127.0.0.1:63615`）
- **打开界面**：内置 WebView 直接进对话页，支持登录弹窗。点输入框旁的「＋」再选「文件」，即可打开 Android 系统文件选择器。
- **复制链接**：把带 token 的地址复制出来，粘到别的浏览器
- **卸载 DSH**：打开管理页，选择「卸载」清除 DSH 本体、配置、会话和工作区
- **升级 DSH**：管理页检测到旧版时出现；升级 Node.js / DSH 并重启服务，保留登录状态、会话、工作区与已有配置
- **重新安装（修复）**：已是当前版本时，在管理页重建控制服务并启动 Web，保留已有 Ubuntu 环境、登录状态、会话和工作区，不改变 DSH 版本。覆盖安装 APK 后，可以使用此入口补齐缺失的 pnpm。

安装、升级和修复都会检查 pnpm。缺失时，安装器从 APK 内的官方 pnpm 10.34.9 包离线安装。

状态卡显示服务状态和端口，管理页显示已安装的 DSH 版本。启动器、安装管理和确认对话框自动跟随 Android 的浅色与深色模式。内置网页在「设置 → 通用 → 外观」选中「跟随系统」时同步切换。

## 设备上的布局

```
/data/local/dsh/
  rootfs/                  Ubuntu 24.04 Noble base（aarch64, glibc）
  home/                    bind 到 chroot 的 /root（DSH_HOME、启动脚本、控制服务）
  bin/                     boot.sh / stop.sh / start-control.sh
/data/dsh-workspace/       bind 到 chroot 的 /data/dsh-workspace（工作区，/workspace 是软链）
```

控制服务在 chroot 中监听 `127.0.0.1:63616`。应用使用私有目录中的凭据访问 `/status`、`/url`、`/start`、`/stop` 和 `/log`。重启 Android 后，打开启动器会恢复控制服务。停止 Web 后，控制服务继续接收启动请求。

## 可选模块：让 DSH 改写 /system（且开机不被还原）

Android 10 以后 `/system` 是只读的 erofs + dm-verity，Magisk / KernelSU 的「临时挂载」又活不过重启。`module/` 里是一个配套模块 `dsh-system`，用**目录级 overlayfs** 把改动落到 `/data`：

```
/data/adb/modules/dsh-system/
  upper/system/etc/hosts        ← 你写的新内容（按绝对路径镜像）
  whiteout/system/etc/xxx       ← 标记删除
  ovl/system%etc/upper|work     ← overlay 的 upperdir / workdir
```

开机时 `post-fs-data.sh` 在每个被改过的目录上挂一层 overlay（`lowerdir=/system/etc` + `upperdir` 指向模块目录），重启后自动重挂，**不会被系统还原**；不需要改真实分区、不需要关 verity、也不需要重新打包 system 镜像。

安装：

```sh
# 手动（推荐，root shell 里）
sh /sdcard/module/install.sh
# 或者把 dist/DSH-System-2.0.zip 丢进 KernelSU / Magisk 的「从本地安装」
```

用法（宿主 shell 里）：

```sh
dsh-sys status                       # 后端能力、挂了多少
dsh-sys put ./hosts /system/etc/hosts # 覆盖或新增，立刻生效
dsh-sys rm /system/etc/thermal.conf   # 让系统看不到这个文件
dsh-sys ls                           # 已保存的改动
dsh-sys reset /system/etc/hosts      # 撤销一条
dsh-sys reset-all                    # 全撤销并卸载
```

在 DSH 里（chroot 内）直接调用同名命令即可——`/opt/dsh-system` 是模块目录的 bind，`dsh-sys` 会以纯文件协议把请求塞进 `queue/`，由宿主侧 `dsh-sysd` 在**全局挂载命名空间**完成挂载，所以 chroot 里的进程也能改到系统视图。

几个约束：

- 内核要支持 `CONFIG_OVERLAY_FS`（KernelSU 常规内核都带）。探测失败会退化成 `bind`——只能覆盖**已存在**的文件，新增文件无效，日志里会写 `WARN overlay 不可用`
- 改动是「覆盖」不是「替换」：文件在磁盘上原样保留，卸载模块后立刻回到出厂状态
- 挂载发生在 `system_server` 启动前后，改 `/system/framework` 之类的核心文件属于自找麻烦，改 `/system/etc`、`/system/bin` 下的单个文件足够
- 写 `/system/etc/hosts` 这类文件时，App 进程要重启才能看到新内容（libc 缓存）
- 新文件默认带 `/data` 的 `app_data_file` 标签，给系统读会被 SELinux 挡。要让它「像系统文件」：`dsh-sys ctx u:object_r:system_file:s0`（写进 `context` 文件，之后每次挂载都用 `context=` 选项）
- 卸载前先 `dsh-sys reset-all`，或者直接跑 `uninstall.sh`。挂载本来就活不过重启，撤模块再重启一定是干净的；要防的是**当前这次开机**——模块目录一删，overlay 的 upperdir 就没了，挂载变悬空（读 lower 还行，写入 EIO、`umount` 可能卡住），只能重启恢复
- 模块被**禁用**（不是删除）时 Magisk / KernelSU 不跑它的 `post-fs-data.sh`，开机不会重挂，系统就是原样——这正是「关掉模块即还原」的语义

构建产物：`dist/DSH-System-2.0.zip`（`build.ps1` 末尾自动打包）。

## 目录结构

```
apk/
  AndroidManifest.xml          清单（单 Activity 入口 InstallerActivity）
  res/                         自适应图标（鲸鱼）
  src/com/dsh/launcher/        InstallerActivity / MainActivity / WebActivity / Tasks / Tasks2
installer/assets/
  dsh-install.sh               完整安装流程（root 执行）
  dsh-uninstall.sh             卸载与残留校验
  pnpm-10.34.9.tgz             npm 官方发行包（内含 MIT 许可证）
device-scripts/                调试用的设备侧脚本（部署到 /data/local/tmp）
module/                        可选配套 Magisk / KernelSU 模块（dsh-system）
  module.prop
  post-fs-data.sh              开机早期把已保存的改动挂回去
  service.sh                   拉起 dsh-sysd 守护进程
  bin/lib.sh                   挂载逻辑（overlay 优先，bind 兜底）
  bin/dsh-sys                  宿主机 CLI
  bin/dsh-sys-client           chroot 内 CLI（纯文件协议）
  bin/dsh-sysd                 全局命名空间守护进程
  install.sh                   手动安装 / 卸载
  META-INF/                    Magisk / KernelSU zip 安装入口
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

产物落在 `dist/DSH-2.2.apk`。脚本依次跑 `aapt2 compile → aapt2 link → javac → d8 → zipalign → apksigner`。

改图标：把 256×256 PNG 放到 `tools/icon/exe/exe-256x256.png`，跑 `tools\gen-icons.ps1`。

> 含中文的 `.ps1` 必须存成 **UTF-8 with BOM**，否则 Windows PowerShell 5.1 会按 ANSI 解析并报「意外的标记」。

## 技术要点（踩过的坑）

1. **`process.platform === 'android'`**
   Termux 的 Node 是 `--dest-os=android` 编译的，`platform` 不是 `linux`，DSH 的原生模块按 `linux-arm64-gnu` 找 binding 会失败。3.0 换用 Ubuntu glibc + 官方 linux-arm64 的 Node（由 NodeSource deb 安装），这个问题从根上消失，`node-addon-require-builtin` 与 `flock.js` 都不再需要 patch，`--expose-internals` 也不再需要。

2. **`flock is not supported on android-arm64`**
   只认 linux/darwin 的 `node-addon-system/lib/flock.js` 在 1.0 里必须打 no-op 补丁；3.0 的 `platform` 是 `linux`（glibc 变体）无需处理。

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

8. **Web 和控制服务独立运行**
   控制服务监听 63616，Web 监听 63615。守护进程分别检查两个端口。用户主动停止 Web 时会写入暂停标记，下一次点「启动」时清除。Web 启动成功后，控制服务从启动日志读取当前登录链接。

## 版本记录

**2.2**

- APK 固定安装 DSH `0.4.0-rc.1`，运行环境升级到 Node.js 24（要求 `>= 24.22.3`）。两个 npm 源都只安装精确版本，并在安装后校验实际版本。
- 新增旧版升级入口：覆盖安装后打开即显示「升级 DSH」。升级前暂停 watchdog、控制服务和 Web，更新 Node.js / DSH 后自动恢复服务，保留登录状态、会话、工作区与已有配置。
- 「重新安装（修复）」不再顺带安装 `@latest`，只修复当前版本的服务与缺失的 pnpm。

**2.1**

- Android 应用名称更新为「DSH for Android」。
- 安装、修复和卸载页沿用启动器的标题、状态卡、按钮和日志样式。
- 安装、修复和卸载的两步确认弹窗沿用启动器的卡片和按钮。原生界面随 Android 切换深浅色，切换时保留操作进度。
- 修复从 Termux 1.0 迁移时会话目录与工作区登记不一致的问题，并兼容 KernelSU 的绑定挂载检测。
- APK 内置 pnpm 10.34.9，内置 WebView 可从 Android 系统文件选择器添加附件。

**2.0**（修复版）

- 修复 PGKM10 上控制服务凭据不匹配和旧进程残留造成的「控制服务拒绝访问」。
- 启动器与内置 WebView 使用当前 Web 服务生成的登录链接，可在服务重启后刷新链接。
- 「重新安装（修复）」复用现有 Ubuntu 运行环境。手动停止 Web 后，守护进程等待用户重新启动。

**3.0**（待实机验证）
- **rootfs 从 Alpine 换为 Ubuntu 24.04 Noble base（glibc）**，Node 22 由 NodeSource 官方 deb 安装——彻底解决 Alpine musl + node22 + dsh 0.2.2-rc.5 原生层 SIGSEGV（每次拉完模型列表必崩，exit 139）
- SEGV 引发的连锁：控制服务监督重启循环 → load 20+ → 联发科 `wdtk-*` 硬件看门狗线程饿死 → 整机 Watchdog 强制复位。换 glibc 从根上断掉这条链
- 启动命令去掉 `--expose-internals`、`--require netguard.cjs`（glibc 下原生模块直接可用）
- 版本号 versionCode 53 / versionName 3.0

**2.0**（实机验证通过，已发布）
- 安装器与启动器合并成单一 APK（`com.dsh.launcher`），一个图标
- 去掉 Termux 依赖：Ubuntu glibc rootfs + chroot，安装/卸载全自动
- rootfs 内置进 APK，安装不再依赖设备上有 curl / wget
- 工作区固定为 `/data/dsh-workspace` 并自动登记为默认工作区，首次安装即建好
- 从 1.0 迁移：凭据、会话、storages 自动搬运，会话目录名同步还原
- 卸载重写：先 umount 再删目录，末尾做残留校验
- 已安装时打开 app 直接进启动器，卸载入口移到启动器底部，另有「重新安装（修复）」
- 安装/卸载均为两次确认对话框，取消即中止
- 修「web 起了但 app 说未运行」：启动流程补拉控制服务，app 侧加降级路径
- 修工作区自引用软链与挂载叠加（同一 bind 曾叠到 79 层）
- 附带模块 `dsh-system`（目录级 overlayfs 改写 `/system`）仍在实验，未随本版发布


**1.0** — 首个公开版本：安装器 + 启动器两个 APK，基于 Termux + dpkg。

## 许可

MIT
