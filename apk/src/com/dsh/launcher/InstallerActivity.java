package com.dsh.launcher;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.DialogInterface;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.Typeface;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.text.method.ScrollingMovementMethod;
import android.util.TypedValue;
import android.view.Gravity;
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

    final Handler ui = new Handler(Looper.getMainLooper());

    TextView statusView;
    TextView logView;
    ScrollView logScroll;
    Button actionButton;
    TextView repairView;
    LinearLayout centerBox;

    String suPath = null;
    boolean suMaster = false;
    boolean installed = false;
    boolean panelMode = false;
    int mode = MODE_BUSY;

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
        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setBackgroundColor(Color.parseColor("#F7F7F8"));
        root.setPadding(dp(24), dp(24), dp(24), dp(24));

        centerBox = new LinearLayout(this);
        centerBox.setOrientation(LinearLayout.VERTICAL);
        centerBox.setGravity(Gravity.CENTER);
        centerBox.setLayoutParams(new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f));

        TextView title = new TextView(this);
        title.setText("DSH");
        title.setTextSize(TypedValue.COMPLEX_UNIT_SP, 26);
        title.setTextColor(Color.parseColor("#111114"));
        title.setTypeface(Typeface.DEFAULT_BOLD);
        title.setGravity(Gravity.CENTER);
        centerBox.addView(title);

        TextView subtitle = new TextView(this);
        subtitle.setText("DeepSeek Harness · Android");
        subtitle.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13);
        subtitle.setTextColor(Color.parseColor("#8A8A93"));
        subtitle.setGravity(Gravity.CENTER);
        subtitle.setPadding(0, dp(6), 0, dp(28));
        centerBox.addView(subtitle);

        statusView = new TextView(this);
        statusView.setText("正在检测环境…");
        statusView.setTextSize(TypedValue.COMPLEX_UNIT_SP, 15);
        statusView.setTextColor(Color.parseColor("#3C3C43"));
        statusView.setGravity(Gravity.CENTER);
        statusView.setPadding(dp(16), dp(12), dp(16), dp(12));
        statusView.setOnClickListener(new PanelClick(this));
        centerBox.addView(statusView);

        actionButton = new Button(this);
        actionButton.setText("检测中…");
        actionButton.setEnabled(false);
        actionButton.setTextSize(TypedValue.COMPLEX_UNIT_SP, 17);
        actionButton.setAllCaps(false);
        LinearLayout.LayoutParams bp = new LinearLayout.LayoutParams(
                dp(220), dp(56));
        bp.topMargin = dp(14);
        actionButton.setLayoutParams(bp);
        actionButton.setOnClickListener(new InstallerButton(this));
        centerBox.addView(actionButton);

        // 已安装时出现的修复入口：重跑一遍安装脚本，把服务脚本/补丁刷新到最新
        repairView = new TextView(this);
        repairView.setText("重新安装（修复）");
        repairView.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13);
        repairView.setTextColor(Color.parseColor("#8A8A93"));
        repairView.setGravity(Gravity.CENTER);
        repairView.setPadding(0, dp(18), 0, 0);
        repairView.setVisibility(View.GONE);
        repairView.setOnClickListener(new RepairClick(this));
        centerBox.addView(repairView);

        root.addView(centerBox);

        logScroll = new ScrollView(this);
        logScroll.setVisibility(View.GONE);
        LinearLayout.LayoutParams sp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f);
        logScroll.setLayoutParams(sp);

        logView = new TextView(this);
        logView.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11);
        logView.setTextColor(Color.parseColor("#2A2A30"));
        logView.setTypeface(Typeface.MONOSPACE);
        logView.setBackgroundColor(Color.parseColor("#FFFFFF"));
        logView.setPadding(dp(12), dp(12), dp(12), dp(12));
        logView.setMovementMethod(new ScrollingMovementMethod());
        logView.setTextIsSelectable(true);
        logScroll.addView(logView);
        root.addView(logScroll);

        setContentView(root);
    }

    void showRepair(final boolean show) {
        ui.post(new RepairVisibilityPost(this, show));
    }

    int dp(int v) {
        return (int) (v * getResources().getDisplayMetrics().density);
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
            c.setRequestProperty("User-Agent", "DSH-Installer/2.0");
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
        setButton("安装中…", false, MODE_BUSY);
        setStatus("正在安装，请稍候…", Colors.AMBER);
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
