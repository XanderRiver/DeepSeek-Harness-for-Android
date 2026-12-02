package com.dsh.launcher;

import android.app.AlertDialog;
import android.content.DialogInterface;
import android.graphics.Color;
import android.util.Log;
import android.view.View;

import java.io.BufferedReader;
import java.io.InputStream;
import java.io.InputStreamReader;

final class Colors {
    static final int NORMAL = Color.parseColor("#3C3C43");
    static final int GREEN = Color.parseColor("#1E8E3E");
    static final int AMBER = Color.parseColor("#B26A00");
    static final int RED = Color.parseColor("#D93025");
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
        if (act.mode == InstallerActivity.MODE_INSTALL) {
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

final class Confirms {

    static void first(final InstallerActivity act, final boolean install) {
        AlertDialog.Builder b = new AlertDialog.Builder(act);
        b.setTitle(install ? "安装 DSH" : "卸载 DSH");
        b.setMessage(install
                ? "将安装 Node.js、npm、DSH 本体及其依赖。\n\n需要联网，首次安装约需数分钟，期间请保持屏幕常亮。\n\n继续？"
                : "将删除 DSH 本体、配置、登录状态、会话数据与工作区目录。\n\nTermux 里的 Node.js 等运行环境会保留，重装时可直接复用。\n\n操作不可恢复，继续？");
        b.setPositiveButton("继续", new ConfirmFirst(act, install));
        b.setNegativeButton("取消", new CancelClick());
        b.setCancelable(true);
        AlertDialog dlg = b.create();
        dlg.setCanceledOnTouchOutside(false);
        dlg.show();
    }

    static void second(final InstallerActivity act, final boolean install) {
        AlertDialog.Builder b = new AlertDialog.Builder(act);
        b.setTitle("最后确认");
        b.setMessage(install
                ? "即将以 root 身份写入 Termux 系统目录、修改权限并启动后台服务。\n\n确认执行？"
                : "即将以 root 身份删除 DSH 全部文件并移除开机自启。\n\n确认执行？");
        b.setPositiveButton("确认执行", new ConfirmSecond(act, install));
        b.setNegativeButton("取消", new CancelClick());
        b.setCancelable(true);
        AlertDialog dlg = b.create();
        dlg.setCanceledOnTouchOutside(false);
        dlg.show();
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

class CancelClick implements DialogInterface.OnClickListener {
    public void onClick(DialogInterface d, int which) {
        Log.i("DSHCONF", "cancel which=" + which);
        d.dismiss();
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
            act.setStatus("未获得 root 权限\n\n请在 KernelSU 中给「DSH 安装器」授予 root 权限，\n授权后从最近任务划掉本应用再重新打开\n（点此打开 KernelSU）",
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
            if (!act.panelMode) {
                act.openPanel();
                return;
            }
            String raw = act.runSu("cat " + InstallerActivity.DSH_PKG + " 2>/dev/null");
            String v = "";
            java.util.regex.Matcher m = java.util.regex.Pattern
                    .compile("\"version\"\\s*:\\s*\"([^\"]+)\"").matcher(raw);
            if (m.find()) {
                v = m.group(1);
            }
            act.setStatus("DSH 已安装" + (v.isEmpty() ? "" : "  ·  v" + v)
                    + "\n\nroot 权限正常，可以卸载", Colors.GREEN);
            act.setButton("卸载", true, InstallerActivity.MODE_UNINSTALL);
        } else {
            act.installed = false;
            act.setStatus("DSH 未安装\n\nroot 权限正常，可以开始安装\n（无需 Termux，安装器会自带运行环境）", Colors.NORMAL);
            act.setButton("安装", true, InstallerActivity.MODE_INSTALL);
        }
    }
}

class InstallTask extends Thread {
    private final InstallerActivity act;

    InstallTask(InstallerActivity a) {
        act = a;
    }

    public void run() {
        if (!act.writeAsset("dsh-install.sh", InstallerActivity.INSTALL_SH)) {
            act.setStatus("无法释放安装脚本\n\n检查 root 是否已授权本应用", Colors.RED);
            act.setButton("安装", true, InstallerActivity.MODE_INSTALL);
            act.showLog(true);
            return;
        }
        int code = ScriptRunner.run(act, "sh " + InstallerActivity.INSTALL_SH);

        boolean present = act.runSu("test -f " + InstallerActivity.DSH_JS + " && echo DSH_PRESENT").contains("DSH_PRESENT");
        if (code == 0 && present) {
            act.setStatus("安装完成\n\nDSH 已就绪，可返回桌面使用「DSH」", Colors.GREEN);
            act.setButton("卸载", true, InstallerActivity.MODE_UNINSTALL);
        } else {
            act.setStatus("安装未完成（退出码 " + code + "）\n\n请查看下方日志定位原因", Colors.RED);
            act.setButton("重新安装", true, InstallerActivity.MODE_INSTALL);
        }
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
            return;
        }
        int code = ScriptRunner.run(act, "sh " + InstallerActivity.UNINSTALL_SH);

        boolean present = act.runSu("test -f " + InstallerActivity.DSH_JS + " && echo DSH_PRESENT").contains("DSH_PRESENT");
        if (!present) {
            act.setStatus("卸载完成\n\nDSH 已从设备移除", Colors.GREEN);
            act.setButton("安装", true, InstallerActivity.MODE_INSTALL);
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
        act.statusView.setText(text);
        act.statusView.setTextColor(color);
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
        act.logScroll.setVisibility(show ? View.VISIBLE : View.GONE);
        android.widget.LinearLayout.LayoutParams p =
                (android.widget.LinearLayout.LayoutParams) act.centerBox.getLayoutParams();
        if (show) {
            p.weight = 0f;
            p.height = android.view.ViewGroup.LayoutParams.WRAP_CONTENT;
            act.centerBox.setPadding(0, act.dp(12), 0, act.dp(12));
        } else {
            p.weight = 1f;
            p.height = 0;
            act.centerBox.setPadding(0, 0, 0, 0);
        }
        act.centerBox.setLayoutParams(p);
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

    static int run(final InstallerActivity act, String command) {
        Process p;
        try {
            p = Runtime.getRuntime().exec(act.suArgv(command));
        } catch (Exception e) {
            act.appendLog("启动进程失败: " + e.getMessage());
            return -1;
        }

        try {
            p.getOutputStream().close();
        } catch (Exception ignored) {
        }

        Thread drain = new Thread(new ErrDrain(act, p.getErrorStream()));
        drain.start();

        try {
            BufferedReader r = new BufferedReader(new InputStreamReader(p.getInputStream(), "UTF-8"));
            String line;
            while ((line = r.readLine()) != null) {
                act.appendLog(line);
                act.noteStep(line);
            }
            r.close();
            int code = p.waitFor();
            drain.join(3000);
            return code;
        } catch (Exception e) {
            act.appendLog("读取输出失败: " + e.getMessage());
            try {
                p.destroy();
            } catch (Exception ignored) {
            }
            return -1;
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
