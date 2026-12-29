package com.dsh.launcher;

import android.app.Dialog;
import android.content.DialogInterface;
import android.util.Log;
import android.view.View;

import java.io.BufferedReader;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.math.BigInteger;

final class Colors {
    static final int NORMAL = R.color.accent;
    static final int GREEN = R.color.success;
    static final int AMBER = R.color.warning;
    static final int RED = R.color.danger;
}

final class Versions {
    private Versions() {
    }

    /** 比较 SemVer 2.0 优先级（忽略构建元数据）；仅用于决定是否提示升级。 */
    static boolean isOlder(String installed, String target) {
        return compare(installed, target) < 0;
    }

    static int compare(String left, String right) {
        String a = normalize(left);
        String b = normalize(right);
        if (a.isEmpty() || b.isEmpty()) {
            return 0;
        }
        int ha = a.indexOf('-');
        int hb = b.indexOf('-');
        String coreA = ha < 0 ? a : a.substring(0, ha);
        String coreB = hb < 0 ? b : b.substring(0, hb);
        String[] x = coreA.split("\\.", -1);
        String[] y = coreB.split("\\.", -1);
        for (int i = 0; i < Math.max(x.length, y.length); i++) {
            BigInteger nx = i < x.length ? number(x[i]) : BigInteger.ZERO;
            BigInteger ny = i < y.length ? number(y[i]) : BigInteger.ZERO;
            int c = nx.compareTo(ny);
            if (c != 0) {
                return c;
            }
        }
        if (ha < 0 || hb < 0) {
            return ha < 0 ? (hb < 0 ? 0 : 1) : -1;
        }
        String[] px = a.substring(ha + 1).split("\\.", -1);
        String[] py = b.substring(hb + 1).split("\\.", -1);
        for (int i = 0; i < Math.max(px.length, py.length); i++) {
            if (i >= px.length) {
                return -1;
            }
            if (i >= py.length) {
                return 1;
            }
            boolean dx = digits(px[i]);
            boolean dy = digits(py[i]);
            int c;
            if (dx && dy) {
                c = new BigInteger(px[i]).compareTo(new BigInteger(py[i]));
            } else if (dx != dy) {
                c = dx ? -1 : 1;
            } else {
                c = px[i].compareTo(py[i]);
            }
            if (c != 0) {
                return c;
            }
        }
        return 0;
    }

    private static String normalize(String s) {
        String v = s == null ? "" : s.trim();
        if (v.startsWith("v") || v.startsWith("V")) {
            v = v.substring(1);
        }
        int plus = v.indexOf('+');
        return plus < 0 ? v : v.substring(0, plus);
    }

    private static BigInteger number(String s) {
        try {
            return new BigInteger(s);
        } catch (NumberFormatException e) {
            return BigInteger.ZERO;
        }
    }

    private static boolean digits(String s) {
        if (s.isEmpty()) {
            return false;
        }
        for (int i = 0; i < s.length(); i++) {
            if (s.charAt(i) < '0' || s.charAt(i) > '9') {
                return false;
            }
        }
        return true;
    }
}

class InstallerButton implements View.OnClickListener {
    private final InstallerActivity act;

    InstallerButton(InstallerActivity a) {
        act = a;
    }

    public void onClick(View v) {
        if (act.isBusy()) {
            return;
        }
        if (act.suPath == null) {
            act.setStatus("未获得 root 权限", Colors.RED);
            return;
        }
        if (act.mode == InstallerActivity.MODE_INSTALL || act.mode == InstallerActivity.MODE_UPGRADE) {
            Confirms.first(act, true);
        } else if (act.mode == InstallerActivity.MODE_UNINSTALL) {
            Confirms.first(act, false);
        }
    }
}

class PanelClick implements View.OnClickListener {
    private final InstallerActivity act;

    PanelClick(InstallerActivity a) {
        act = a;
    }

    public void onClick(View v) {
        if (act.isBusy()) {
            return;
        }
        if (act.suPath == null) {
            act.openRootManager();
            return;
        }
        if (act.installed) {
            act.openPanel();
        }
    }
}

class RepairClick implements View.OnClickListener {
    private final InstallerActivity act;

    RepairClick(InstallerActivity a) {
        act = a;
    }

    public void onClick(View v) {
        if (act.isBusy() || act.suPath == null) {
            return;
        }
        Confirms.first(act, act.mode != InstallerActivity.MODE_UPGRADE);
    }
}

class RepairVisibilityPost implements Runnable {
    private final InstallerActivity act;
    private final boolean show;

    RepairVisibilityPost(InstallerActivity a, boolean s) {
        act = a;
        show = s;
    }

    public void run() {
        act.setSecondaryVisible(show);
    }
}

final class Confirms {

    static void first(InstallerActivity act, boolean install) {
        boolean upgrade = install && act.needsUpgrade();
        boolean repair = install && act.installed && !upgrade;
        String title = upgrade ? "升级 DSH" : repair ? "修复 DSH" : install ? "安装 DSH" : "卸载 DSH";
        String message = upgrade
                ? "将把 DSH 从 v" + act.installedVersion + " 升级到 v" + InstallerActivity.DSH_VERSION
                    + "，并更新 Node.js 运行环境。\n\n需要联网下载运行环境和依赖，期间服务会暂停；登录状态、会话和工作区会保留。\n\n继续？"
                : repair
                    ? "将刷新并重启 DSH 服务，保留已安装的运行环境、登录状态、会话和工作区。\n\n继续？"
                    : install
                        ? "将安装 Node.js、npm、DSH 本体及其依赖。\n\n需要联网，首次安装约需数分钟，期间请保持屏幕常亮。\n\n继续？"
                        : "将删除 DSH 本体、配置、登录状态、会话数据与工作区目录。\n\n运行环境会保留，重装时可直接复用。\n\n操作不可恢复，继续？";
        Dialog dialog = LauncherUi.confirmation(act, title, message, "继续", !install,
                new ConfirmFirst(act, install));
        act.showConfirmation(dialog, install, false);
    }

    static void second(InstallerActivity act, boolean install) {
        boolean upgrade = install && act.needsUpgrade();
        String message = upgrade
                ? "即将以 root 身份更新运行环境和 DSH，完成后重启后台服务。\n\n确认执行？"
                : install
                    ? "即将以 root 身份写入应用私有目录、设置权限并启动后台服务。\n\n确认执行？"
                    : "即将以 root 身份删除 DSH 全部文件并移除开机自启。\n\n确认执行？";
        Dialog dialog = LauncherUi.confirmation(act, upgrade ? "最后确认升级" : "最后确认", message, "确认执行", !install,
                new ConfirmSecond(act, install));
        act.showConfirmation(dialog, install, true);
    }
}

class ConfirmFirst implements DialogInterface.OnClickListener {
    private final InstallerActivity act;
    private final boolean install;

    ConfirmFirst(InstallerActivity a, boolean i) {
        act = a;
        install = i;
    }

    public void onClick(DialogInterface d, int which) {
        Log.i("DSHCONF", "first-positive which=" + which);
        // 直接在同一触摸事件里 show 下一个对话框，会让新对话框窗口接收
        // 这次点击剩余的 up 事件，等于替用户把「确认执行」也点掉了。
        // 延后 400ms，脱离当前事件流。
        act.ui.postDelayed(new SecondDialogPost(act, install), 400L);
    }
}

class SecondDialogPost implements Runnable {
    private final InstallerActivity act;
    private final boolean install;

    SecondDialogPost(InstallerActivity a, boolean i) {
        act = a;
        install = i;
    }

    public void run() {
        if (act.isFinishing() || act.isDestroyed()) {
            return;
        }
        Confirms.second(act, install);
    }
}

class ConfirmSecond implements DialogInterface.OnClickListener {
    private final InstallerActivity act;
    private final boolean install;

    ConfirmSecond(InstallerActivity a, boolean i) {
        act = a;
        install = i;
    }

    public void onClick(DialogInterface d, int which) {
        Log.i("DSHCONF", "second-positive which=" + which);
        act.armConfirm();
        if (install) {
            act.startOfficialInstall();
        } else {
            act.startOfficialUninstall();
        }
    }
}

class DetectTask extends Thread {
    private final InstallerActivity act;

    DetectTask(InstallerActivity a) {
        act = a;
    }

    public void run() {
        act.setButton("检测中…", false, InstallerActivity.MODE_BUSY);
        act.setStatus("正在检测环境…", Colors.NORMAL);

        String[] candidates = {"su", "/system/bin/su", "/system/xbin/su", "/sbin/su",
                "/debug_ramdisk/su", "/system/sbin/su"};
        String found = null;
        StringBuilder diag = new StringBuilder();
        for (String c : candidates) {
            try {
                Process p = Runtime.getRuntime().exec(new String[]{c, "-c", "id"});
                String out = InstallerActivity.readAll(p.getInputStream());
                String err = InstallerActivity.readAll(p.getErrorStream());
                int code = p.waitFor();
                diag.append(c).append(" code=").append(code)
                        .append(" out=").append(out.trim())
                        .append(" err=").append(err.trim()).append('\n');
                if (code == 0 && (out + err).contains("uid=0")) {
                    found = c;
                    break;
                }
            } catch (Exception e) {
                diag.append(c).append(" EX ").append(e.getClass().getSimpleName()).append('\n');
            }
        }
        act.appendLog("== root 探测 ==");
        act.appendLog(diag.toString());

        if (found == null) {
            act.suPath = null;
            act.setStatus("未获得 root 权限\n\n请在 KernelSU 中给「DSH」授予 root 权限，\n授权后从最近任务划掉本应用再重新打开\n（点此打开 KernelSU）",
                    Colors.RED);
            act.setButton("无 root 权限", false, InstallerActivity.MODE_FAILED);
            return;
        }

        act.suPath = found;

        boolean master = false;
        try {
            Process mp = Runtime.getRuntime().exec(new String[]{found, "-M", "-c", "id"});
            String mo = InstallerActivity.readAll(mp.getInputStream());
            String me = InstallerActivity.readAll(mp.getErrorStream());
            int mc = mp.waitFor();
            master = mc == 0 && (mo + me).contains("uid=0");
            act.appendLog("su -M 探测: code=" + mc + " out=" + mo.trim() + " err=" + me.trim());
        } catch (Exception e) {
            act.appendLog("su -M 探测异常: " + e.getClass().getSimpleName());
        }
        act.suMaster = master;

        String res = act.runSu("echo NS_OK; "
                + "{ command -v chroot >/dev/null 2>&1 || [ -x /data/adb/ksu/bin/busybox ] || [ -x /system/xbin/busybox ]; } "
                + "&& echo CHROOT_OK || echo CHROOT_MISSING; "
                + "test -f " + InstallerActivity.DSH_JS + " && echo DSH_PRESENT || echo DSH_MISSING");
        act.appendLog("probe: " + res.trim().replace("\n", " | "));

        if (res.contains("CHROOT_MISSING")) {
            act.installed = false;
            act.setStatus("系统缺少 chroot\n\n无法创建运行环境，请检查 root 权限是否完整", Colors.RED);
            act.setButton("重新检测", true, InstallerActivity.MODE_INSTALL);
            return;
        }

        if (res.contains("DSH_PRESENT")) {
            act.installed = true;
            String raw = act.runSu("cat " + InstallerActivity.DSH_PKG + " 2>/dev/null");
            String v = "";
            java.util.regex.Matcher m = java.util.regex.Pattern
                    .compile("\"version\"\\s*:\\s*\"([^\"]+)\"").matcher(raw);
            if (m.find()) {
                v = m.group(1);
            }
            act.installedVersion = v;
            act.updateAvailable = !v.isEmpty() && Versions.isOlder(v, InstallerActivity.DSH_VERSION);
            if (!act.panelMode) {
                String status = MainActivity.api(act, "/status");
                if (!status.contains("\"running\"")) {
                    String recovery = InstallerActivity.DSH_ROOT + "/bin/ensure-control.sh";
                    act.runSu("if [ -x " + recovery + " ]; then sh " + recovery + "; fi");
                }
                if (!act.updateAvailable) {
                    act.openPanel();
                    return;
                }
            }
            if (act.updateAvailable) {
                act.setStatus("发现 DSH 更新\n\n已安装  ·  v" + v + "\n新版 APK  ·  v"
                        + InstallerActivity.DSH_VERSION
                        + "\n\n升级需要联网；保留登录状态、会话和工作区。", Colors.AMBER);
                act.setButton("升级 DSH", true, InstallerActivity.MODE_UPGRADE);
                act.showRepair(true);
                return;
            }
            act.setStatus("DSH 已安装" + (v.isEmpty() ? "" : "  ·  v" + v)
                    + "\n\nroot 权限正常，可以卸载", Colors.GREEN);
            act.setButton("卸载", true, InstallerActivity.MODE_UNINSTALL);
            act.showRepair(true);
        } else {
            act.installed = false;
            act.setStatus("DSH 未安装\n\nroot 权限正常，可以开始安装", Colors.NORMAL);
            act.setButton("安装", true, InstallerActivity.MODE_INSTALL);
            act.showRepair(false);
        }
    }
}

class InstallTask extends Thread {
    private final InstallerActivity act;

    InstallTask(InstallerActivity a) {
        act = a;
    }

    public void run() {
        boolean upgrading = act.needsUpgrade();
        if (!act.writeAsset("dsh-migrate.cjs", InstallerActivity.TMP_DIR + "/dsh-migrate.cjs")
                || !act.writeAsset("pnpm-10.34.9.tgz", InstallerActivity.TMP_DIR + "/pnpm-10.34.9.tgz")
                || !act.writeAsset("dsh-install.sh", InstallerActivity.INSTALL_SH)) {
            act.setStatus(upgrading ? "无法释放升级资源\n\n检查 root 是否已授权本应用"
                    : "无法释放安装资源\n\n检查 root 是否已授权本应用", Colors.RED);
            act.setButton(upgrading ? "重试升级" : "安装", true,
                    upgrading ? InstallerActivity.MODE_UPGRADE : InstallerActivity.MODE_INSTALL);
            act.showRepair(upgrading);
            act.showLog(true);
            return;
        }
        boolean ubuntu = act.installed && act.runSu("grep -qi '^ID=ubuntu$' " + InstallerActivity.ROOTFS_MARK
                + " && echo UBUNTU").trim().equals("UBUNTU");
        if (!ubuntu && !act.prepareRootfs()) {
            act.setStatus("Ubuntu 系统包不可用\n\n检查网络后再试", Colors.RED);
            act.setButton(upgrading ? "重试升级" : "重新安装", true,
                    upgrading ? InstallerActivity.MODE_UPGRADE : InstallerActivity.MODE_INSTALL);
            return;
        }
        String command = "sh " + InstallerActivity.INSTALL_SH
                + (upgrading ? " --upgrade" : ubuntu ? " --repair" : "");
        int code = ScriptRunner.run(act, command, InstallerActivity.LOG_INSTALL);

        boolean present = act.runSu("test -f " + InstallerActivity.DSH_JS + " && echo DSH_PRESENT").contains("DSH_PRESENT");
        if (code == 0 && present) {
            if (upgrading) {
                act.markUpdated();
            }
            act.setStatus(upgrading ? "升级完成\n\n正在进入启动器…" : "安装完成\n\n正在进入启动器…", Colors.GREEN);
            act.setButton("卸载", true, InstallerActivity.MODE_UNINSTALL);
            act.showRepair(true);
            act.ui.postDelayed(new JumpPost(act), 1200L);
        } else {
            act.setStatus((upgrading ? "升级未完成" : "安装未完成") + "（退出码 " + code
                    + "）\n\n请查看下方日志定位原因", Colors.RED);
            act.setButton(upgrading ? "重试升级" : "重新安装", true,
                    upgrading ? InstallerActivity.MODE_UPGRADE : InstallerActivity.MODE_INSTALL);
            act.showRepair(true);
        }
    }
}

/** UI 线程：安装完成后自动进启动器。 */
class JumpPost implements Runnable {
    private final InstallerActivity act;

    JumpPost(InstallerActivity a) {
        act = a;
    }

    public void run() {
        if (act.isFinishing() || act.isDestroyed()) return;
        act.gotoMain();
    }
}

class UninstallTask extends Thread {
    private final InstallerActivity act;

    UninstallTask(InstallerActivity a) {
        act = a;
    }

    public void run() {
        if (!act.writeAsset("dsh-uninstall.sh", InstallerActivity.UNINSTALL_SH)) {
            act.setStatus("无法释放卸载脚本\n\n检查 root 是否已授权本应用", Colors.RED);
            act.setButton("卸载", true, InstallerActivity.MODE_UNINSTALL);
            act.showRepair(true);
            return;
        }
        int code = ScriptRunner.run(act, "sh " + InstallerActivity.UNINSTALL_SH, InstallerActivity.LOG_UNINSTALL);

        boolean present = act.runSu("test -f " + InstallerActivity.DSH_JS + " && echo DSH_PRESENT").contains("DSH_PRESENT");
        if (!present) {
            act.setStatus("卸载完成\n\nDSH 已从设备移除", Colors.GREEN);
            act.setButton("安装", true, InstallerActivity.MODE_INSTALL);
            act.showRepair(false);
        } else {
            act.setStatus("卸载未完成（退出码 " + code + "）\n\n请查看下方日志定位原因", Colors.RED);
            act.setButton("重新卸载", true, InstallerActivity.MODE_UNINSTALL);
        }
    }
}

final class StatusPost implements Runnable {
    private final InstallerActivity act;
    private final String text;
    private final int color;

    StatusPost(InstallerActivity a, String t, int c) {
        act = a;
        text = t;
        color = c;
    }

    public void run() {
        act.applyStatus(text, color);
    }
}

final class ButtonPost implements Runnable {
    private final InstallerActivity act;
    private final String text;
    private final boolean enabled;
    private final int newMode;

    ButtonPost(InstallerActivity a, String t, boolean e, int m) {
        act = a;
        text = t;
        enabled = e;
        newMode = m;
    }

    public void run() {
        act.actionButton.setText(text);
        act.actionButton.setEnabled(enabled);
        act.mode = newMode;
        act.applyActionColors();
        act.syncSecondary();
    }
}

final class LogShowPost implements Runnable {
    private final InstallerActivity act;
    private final boolean show;

    LogShowPost(InstallerActivity a, boolean s) {
        act = a;
        show = s;
    }

    public void run() {
        act.setLogVisibility(show);
    }
}

final class LogAppendPost implements Runnable {
    private final InstallerActivity act;
    private final String line;

    LogAppendPost(InstallerActivity a, String l) {
        act = a;
        line = l;
    }

    public void run() {
        act.logView.append(line + "\n");
        android.text.Layout lay = act.logView.getLayout();
        if (lay != null) {
            int amount = lay.getLineTop(act.logView.getLineCount()) - act.logScroll.getHeight();
            if (amount > 0) {
                act.logScroll.scrollTo(0, amount);
            }
        }
    }
}

final class LogClearPost implements Runnable {
    private final InstallerActivity act;

    LogClearPost(InstallerActivity a) {
        act = a;
    }

    public void run() {
        act.logView.setText("");
    }
}

final class ScriptRunner {

    /**
     * 后台跑脚本，再轮询日志文件。
     *
     * 这么绕是为了两件事：
     * 1. setsid 让脚本脱离 App 的 su 会话——界面被回收、App 被系统杀掉时安装不会跟着断；
     * 2. 输出进文件而不是管道，卡住之后还能从 /data/local/tmp 捡回现场。
     */
    static int run(final InstallerActivity act, String command, String logPath) {
        String launch = "rm -f '" + logPath + "'; "
                + "nohup setsid " + command + " > '" + logPath + "' 2>&1 < /dev/null & echo STARTED";
        try {
            Process p = Runtime.getRuntime().exec(act.suArgv(launch));
            p.getOutputStream().close();
            BufferedReader r = new BufferedReader(new InputStreamReader(p.getInputStream(), "UTF-8"));
            String first = r.readLine();
            while (r.readLine() != null) {
                // 丢掉多余输出
            }
            r.close();
            p.waitFor();
            if (first == null || !first.contains("STARTED")) {
                act.appendLog("无法在后台启动脚本（root 授权是否仍然有效？）");
                return -1;
            }
        } catch (Exception e) {
            act.appendLog("启动进程失败: " + e.getMessage());
            return -1;
        }

        long deadline = System.currentTimeMillis() + 30L * 60 * 1000;
        int shown = 0;
        while (System.currentTimeMillis() < deadline) {
            try {
                Thread.sleep(1200);
            } catch (InterruptedException e) {
                return -1;
            }
            String body = act.runSu("cat '" + logPath + "' 2>/dev/null");
            if (body.isEmpty()) {
                continue;
            }
            boolean complete = body.endsWith("\n");
            String[] lines = body.split("\n", -1);
            int limit = complete ? lines.length : lines.length - 1;
            for (int i = shown; i < limit; i++) {
                String line = lines[i];
                if (line.isEmpty()) {
                    continue;
                }
                if (line.contains("__DSH_DONE__")) {
                    act.appendLog(line);
                    return parseCode(line);
                }
                act.appendLog(line);
                act.noteStep(line);
            }
            shown = limit;
        }
        act.appendLog("超时：30 分钟内没有完成，日志停在 " + logPath);
        return -1;
    }

    private static int parseCode(String line) {
        int i = line.indexOf("__DSH_DONE__");
        String tail = line.substring(i + "__DSH_DONE__".length()).trim();
        try {
            return Integer.parseInt(tail);
        } catch (Exception e) {
            return 0;
        }
    }
}

class ErrDrain implements Runnable {
    private final InstallerActivity act;
    private final InputStream stream;

    ErrDrain(InstallerActivity a, InputStream s) {
        act = a;
        stream = s;
    }

    public void run() {
        try {
            BufferedReader r = new BufferedReader(new InputStreamReader(stream, "UTF-8"));
            String line;
            while ((line = r.readLine()) != null) {
                act.appendLog(line);
            }
            r.close();
        } catch (Exception ignored) {
        }
    }
}
