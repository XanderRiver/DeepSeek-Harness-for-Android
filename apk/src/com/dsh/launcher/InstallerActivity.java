package com.dsh.launcher;

import android.app.Activity;
import android.app.Dialog;
import android.content.Intent;
import android.content.res.Configuration;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.View;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import java.io.BufferedReader;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.net.HttpURLConnection;
import java.net.URL;

public class InstallerActivity extends Activity {

    /** 与 assets/dsh-install.sh 的 DSH_VERSION 保持一致。 */
    static final String DSH_VERSION = "0.4.0-rc.1";
    static final String DSH_ROOT = "/data/local/dsh";
    static final String ROOTFS = DSH_ROOT + "/rootfs";
    static final String ROOTFS_MARK = ROOTFS + "/etc/os-release";
    static final String DSH_JS = ROOTFS + "/usr/lib/node_modules/@deepseek-ai/dsh/lib/bin.js";
    static final String DSH_PKG = ROOTFS + "/usr/lib/node_modules/@deepseek-ai/dsh/package.json";
    static final String TMP_DIR = "/data/local/tmp";
    static final String INSTALL_SH = TMP_DIR + "/dsh-install.sh";
    static final String UNINSTALL_SH = TMP_DIR + "/dsh-uninstall.sh";
    static final String ROOTFS_TARBALL = TMP_DIR + "/ubuntu-rootfs.tar.gz";
    static final String LOG_INSTALL = TMP_DIR + "/dsh-install.log";
    static final String LOG_UNINSTALL = TMP_DIR + "/dsh-uninstall.log";

    /** Android 的 shell 里没有 curl/wget，rootfs 只能由 App 自己下。 */
    static final String[] ROOTFS_URLS = {
            "https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release/ubuntu-base-24.04.1-base-arm64.tar.gz",
            "https://mirrors.tuna.tsinghua.edu.cn/ubuntu-cdimage/ubuntu-base/releases/24.04/release/ubuntu-base-24.04.1-base-arm64.tar.gz",
    };

    static final int MODE_FAILED = 0;
    static final int MODE_INSTALL = 1;
    static final int MODE_UNINSTALL = 2;
    static final int MODE_BUSY = 3;
    static final int MODE_UPGRADE = 4;

    final Handler ui = new Handler(Looper.getMainLooper());

    TextView statusView;
    TextView logView;
    ScrollView logScroll;
    Button actionButton;
    Button repairView;
    private LinearLayout root;
    private TextView title;
    private TextView subtitle;
    private TextView logTitle;
    private int statusColor = R.color.accent;
    private Dialog confirmation;
    private boolean confirmationInstall;
    private boolean confirmationSecond;

    String suPath = null;
    boolean suMaster = false;
    boolean installed = false;
    boolean panelMode = false;
    volatile boolean updateAvailable = false;
    volatile String installedVersion = "";
    int mode = MODE_BUSY;
    private boolean secondaryVisible = false;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        panelMode = getIntent() != null && getIntent().getBooleanExtra("panel", false);
        buildUi();
        new DetectTask(this).start();
    }

    @Override
    protected void onResume() {
        super.onResume();
        if (mode != MODE_BUSY) {
            new DetectTask(this).start();
        }
    }

    private void buildUi() {
        root = LauncherUi.content(this);
        title = LauncherUi.text(this, "DSH 安装管理", 26);
        root.addView(title);

        subtitle = LauncherUi.text(this, "DeepSeek Harness · Android", 12);
        subtitle.setPadding(0, dp(4), 0, dp(20));
        root.addView(subtitle);

        statusView = LauncherUi.text(this, "正在检测环境…", 15);
        statusView.setOnClickListener(new PanelClick(this));
        root.addView(statusView, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));

        LinearLayout actions = new LinearLayout(this);
        actions.setPadding(0, dp(16), 0, 0);
        actionButton = LauncherUi.button(this, "检测中…");
        actionButton.setEnabled(false);
        actionButton.setOnClickListener(new InstallerButton(this));
        actions.addView(actionButton, actionWeight());
        repairView = LauncherUi.button(this, "重新安装（修复）");
        repairView.setVisibility(View.GONE);
        repairView.setOnClickListener(new RepairClick(this));
        actions.addView(repairView, actionWeight());
        root.addView(actions);

        logTitle = LauncherUi.text(this, "日志", 12);
        logTitle.setPadding(0, dp(22), 0, dp(6));
        logTitle.setVisibility(View.GONE);
        root.addView(logTitle);
        logScroll = new ScrollView(this);
        logScroll.setVisibility(View.GONE);
        logView = LauncherUi.logText(this, "");
        logView.setTextIsSelectable(true);
        logScroll.addView(logView);
        root.addView(logScroll, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f));

        applyColors();
        setContentView(root);
    }

    @Override
    public void onConfigurationChanged(Configuration configuration) {
        super.onConfigurationChanged(configuration);
        applyColors();
        if (confirmation != null && confirmation.isShowing()) {
            confirmation.dismiss();
            if (confirmationSecond) {
                Confirms.second(this, confirmationInstall);
            } else {
                Confirms.first(this, confirmationInstall);
            }
        }
    }

    private LinearLayout.LayoutParams actionWeight() {
        LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(
                0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
        params.setMargins(dp(4), 0, dp(4), 0);
        return params;
    }

    private void applyColors() {
        LauncherUi.page(this, root);
        title.setTextColor(getColor(R.color.text));
        subtitle.setTextColor(getColor(R.color.muted));
        LauncherUi.statusCard(statusView);
        statusView.setTextColor(getColor(statusColor));
        applyActionColors();
        syncSecondary();
        logTitle.setTextColor(getColor(R.color.muted));
        LauncherUi.logCard(logScroll, logView);
    }

    void applyActionColors() {
        if (mode == MODE_UNINSTALL) {
            LauncherUi.buttonColors(actionButton, R.color.danger_surface, R.color.danger);
        } else {
            LauncherUi.buttonColors(actionButton, R.color.primary, R.color.on_primary);
        }
    }

    boolean needsUpgrade() {
        return installed && updateAvailable;
    }

    void markUpdated() {
        installedVersion = DSH_VERSION;
        updateAvailable = false;
    }

    /** 次要按钮随状态变化：新版可升级时提供升级，其余情况是修复。 */
    void syncSecondary() {
        if (repairView == null) {
            return;
        }
        boolean show = secondaryVisible && (mode == MODE_UNINSTALL
                || mode == MODE_UPGRADE || mode == MODE_INSTALL);
        repairView.setVisibility(show ? View.VISIBLE : View.GONE);
        if (!show) {
            return;
        }
        boolean offerUninstall = mode == MODE_UPGRADE;
        if (offerUninstall) {
            repairView.setText("卸载 DSH");
            LauncherUi.buttonColors(repairView, R.color.danger_surface, R.color.danger);
        } else {
            repairView.setText(needsUpgrade() ? "升级 DSH" : "重新安装（修复）");
            LauncherUi.buttonColors(repairView, R.color.surface, R.color.accent);
        }
    }

    void applyStatus(String text, int color) {
        statusColor = color;
        statusView.setText(text);
        statusView.setTextColor(getColor(color));
    }

    void setLogVisibility(boolean show) {
        int visibility = show ? View.VISIBLE : View.GONE;
        logTitle.setVisibility(visibility);
        logScroll.setVisibility(visibility);
    }

    void showConfirmation(Dialog dialog, boolean install, boolean second) {
        confirmation = dialog;
        confirmationInstall = install;
        confirmationSecond = second;
        dialog.show();
    }

    void showRepair(final boolean show) {
        ui.post(new RepairVisibilityPost(this, show));
    }

    void setSecondaryVisible(boolean show) {
        secondaryVisible = show;
        syncSecondary();
    }

    int dp(int v) {
        return LauncherUi.dp(this, v);
    }

    void setStatus(String text, int color) {
        ui.post(new StatusPost(this, text, color));
    }

    void setButton(String text, boolean enabled, int newMode) {
        ui.post(new ButtonPost(this, text, enabled, newMode));
    }

    void showLog(boolean show) {
        ui.post(new LogShowPost(this, show));
    }

    void appendLog(String line) {
        ui.post(new LogAppendPost(this, line));
    }

    void clearLog() {
        ui.post(new LogClearPost(this));
    }

    boolean isBusy() {
        return mode == MODE_BUSY;
    }

    void openPanel() {
        try {
            startActivity(new Intent(this, MainActivity.class));
            finish();
        } catch (Exception ignored) {
        }
    }

    /** 安装成功后自动进启动器，省得用户自己找。 */
    void gotoMain() {
        openPanel();
    }

    void openRootManager() {
        String[] pkgs = {"me.weishu.kernelsu", "com.rifsxd.ksunext", "me.bmax.apatch",
                "com.topjohnwu.magisk", "io.github.vvb2060.magisk"};
        for (String p : pkgs) {
            try {
                Intent i = getPackageManager().getLaunchIntentForPackage(p);
                if (i != null) {
                    i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                    startActivity(i);
                    return;
                }
            } catch (Exception ignored) {
            }
        }
        setStatus("未找到 root 管理器\n\n请手动打开 KernelSU 授予 root 权限", Colors.RED);
    }

    void noteStep(String line) {
        if (line.startsWith("STEP:")) {
            String s = line.substring(5).trim();
            setStatus("正在" + s + "…", Colors.AMBER);
        } else if (line.startsWith("FAIL:")) {
            setStatus("失败：" + line.substring(5).trim(), Colors.RED);
        }
    }

    static String readAll(InputStream in) {
        StringBuilder sb = new StringBuilder();
        try {
            BufferedReader r = new BufferedReader(new InputStreamReader(in, "UTF-8"));
            String line;
            while ((line = r.readLine()) != null) {
                sb.append(line).append('\n');
            }
            r.close();
        } catch (Exception ignored) {
        }
        return sb.toString();
    }

    String[] suArgv(String command) {
        if (suPath == null) {
            return null;
        }
        if (suMaster) {
            return new String[]{suPath, "-M", "-c", command};
        }
        return new String[]{suPath, "-c", command};
    }

    String runSu(String command) {
        if (suPath == null) {
            return "";
        }
        try {
            Process p = Runtime.getRuntime().exec(suArgv(command));
            try {
                p.getOutputStream().close();
            } catch (Exception ignored) {
            }
            String out = readAll(p.getInputStream());
            String err = readAll(p.getErrorStream());
            p.waitFor();
            return out + err;
        } catch (Exception e) {
            return "";
        }
    }

    /**
     * 保证 /data/local/tmp/ubuntu-rootfs.tar.gz 就位。
     * 优先用安装包里自带的 rootfs（~30 MB gzip），
     * 万一取不到再走网络下载——系统 shell 里没有 curl/wget，只能 App 自己下。
     */
    boolean prepareRootfs() {
        String size = runSu("stat -c %s '" + ROOTFS_TARBALL + "' 2>/dev/null");
        try {
            if (Long.parseLong(size.trim()) > 20000000L) {
                appendLog("OK: 已有 rootfs 包，跳过释放");
                return true;
            }
        } catch (Exception ignored) {
        }

        if (writeAsset("rootfs.tar.gz", ROOTFS_TARBALL)) {
            // 必须复核尺寸：旧版本 APK 内嵌的是 3.8MB 的 Alpine 包，
            // 写出去后脚本会把它当 Ubuntu 解压，最终在 musl 上 SIGSEGV。
            String after = runSu("stat -c %s '" + ROOTFS_TARBALL + "' 2>/dev/null");
            try {
                if (Long.parseLong(after.trim()) > 20000000L) {
                    appendLog("OK: 已释放内置 rootfs 包");
                    return true;
                }
                appendLog("WARN: 内置 rootfs 尺寸异常（" + after.trim() + "B），改走联网下载");
            } catch (Exception ignored) {
                appendLog("WARN: 无法复核内置 rootfs 尺寸，改走联网下载");
            }
        } else {
            appendLog("WARN: 内置 rootfs 释放失败，改为联网下载");
        }

        File tmp = new File(getCacheDir(), "ubuntu-rootfs.tar.gz");
        for (String url : ROOTFS_URLS) {
            appendLog("下载 rootfs：" + url.replaceFirst("^https://([^/]+)/.*$", "$1"));
            if (!downloadTo(url, tmp)) {
                continue;
            }
            String cmd = "cp '" + tmp.getAbsolutePath() + "' '" + ROOTFS_TARBALL
                    + "' && chmod 644 '" + ROOTFS_TARBALL + "' && echo COPIED";
            if (runSu(cmd).contains("COPIED")) {
                appendLog("OK: rootfs 包已就位（" + tmp.length() + " 字节）");
                return true;
            }
            appendLog("FAIL: 无法把包拷到 " + ROOTFS_TARBALL);
            return false;
        }
        appendLog("FAIL: rootfs 下载失败（三个源都不通）");
        return false;
    }

    /** 直连下载（跟随跳转），带进度。 */
    boolean downloadTo(String url, File dest) {
        InputStream in = null;
        FileOutputStream out = null;
        HttpURLConnection c = null;
        try {
            c = (HttpURLConnection) new URL(url).openConnection();
            c.setInstanceFollowRedirects(true);
            c.setConnectTimeout(15000);
            c.setReadTimeout(120000);
            c.setRequestProperty("User-Agent", "DSH-Installer/2.2");
            int code = c.getResponseCode();
            if (code != 200) {
                appendLog("  源返回 HTTP " + code);
                return false;
            }
            long total = c.getContentLength();
            in = c.getInputStream();
            out = new FileOutputStream(dest);
            byte[] buf = new byte[65536];
            long got = 0L;
            int n;
            int step = -1;
            while ((n = in.read(buf)) > 0) {
                out.write(buf, 0, n);
                got += n;
                if (total > 0) {
                    int pct = (int) (got * 100L / total);
                    if (pct / 20 != step) {
                        step = pct / 20;
                        appendLog("  已下载 " + pct + "%");
                    }
                }
            }
            out.flush();
            out.close();
            out = null;
            in.close();
            in = null;
            return dest.length() > 2000000L;
        } catch (Exception e) {
            appendLog("  失败：" + e);
            return false;
        } finally {
            try {
                if (out != null) out.close();
            } catch (Exception ignored) {
            }
            try {
                if (in != null) in.close();
            } catch (Exception ignored) {
            }
            if (c != null) c.disconnect();
        }
    }

    boolean writeAsset(String name, String dest) {
        InputStream in = null;
        FileOutputStream out = null;
        try {
            in = getAssets().open(name);
            File tmp = new File(getCacheDir(), name);
            out = new FileOutputStream(tmp);
            byte[] buf = new byte[16384];
            int n;
            while ((n = in.read(buf)) > 0) {
                out.write(buf, 0, n);
            }
            out.flush();
            out.close();
            out = null;
            in.close();
            in = null;

            String cmd = "cp '" + tmp.getAbsolutePath() + "' '" + dest + "' && chmod 755 '" + dest + "' && echo COPIED";
            String res = runSu(cmd);
            return res.contains("COPIED");
        } catch (Exception e) {
            return false;
        } finally {
            try {
                if (out != null) out.close();
            } catch (IOException ignored) {
            }
            try {
                if (in != null) in.close();
            } catch (IOException ignored) {
            }
        }
    }

    /** 由第二次确认对话框写入；没有它就不允许真正执行，杜绝绕过双确认。 */
    long confirmToken = 0L;

    void armConfirm() {
        confirmToken = System.currentTimeMillis();
    }

    boolean confirmValid() {
        long t = confirmToken;
        confirmToken = 0L;
        return t != 0L && System.currentTimeMillis() - t < 15000L;
    }

    void startOfficialInstall() {
        if (isBusy()) {
            return;
        }
        if (!confirmValid()) {
            setStatus("需要经过两次确认才能安装", Colors.AMBER);
            return;
        }
        if (suPath == null) {
            setStatus("未获得 root 权限，无法执行", Colors.RED);
            return;
        }
        showLog(true);
        clearLog();
        boolean upgrading = needsUpgrade();
        setButton(upgrading ? "升级中…" : "安装中…", false, MODE_BUSY);
        setStatus(upgrading ? "正在升级，请稍候…" : "正在安装，请稍候…", Colors.AMBER);
        new InstallTask(this).start();
    }

    void startOfficialUninstall() {
        if (isBusy()) {
            return;
        }
        if (!confirmValid()) {
            setStatus("需要经过两次确认才能卸载", Colors.AMBER);
            return;
        }
        if (suPath == null) {
            setStatus("未获得 root 权限，无法执行", Colors.RED);
            return;
        }
        showLog(true);
        clearLog();
        setButton("卸载中…", false, MODE_BUSY);
        setStatus("正在卸载，请稍候…", Colors.AMBER);
        new UninstallTask(this).start();
    }
}
