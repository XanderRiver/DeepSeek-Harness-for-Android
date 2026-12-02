package com.dsh.launcher;

import android.app.Activity;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.net.Uri;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.util.TypedValue;
import android.view.View;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.net.URL;

public class MainActivity extends Activity {

    static final int DEFAULT_PORT = 63615;
    static final int CTRL_PORT = 63616;
    static final String DSH_HOME = "/data/local/dsh/home";
    static final String LOG = DSH_HOME + "/.dsh-run/web.log";

    private final Handler ui = new Handler(Looper.getMainLooper());
    private TextView status;
    private TextView logView;
    private final int port = DEFAULT_PORT;

    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);

        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setBackgroundColor(Color.parseColor("#121214"));
        root.setPadding(dp(20), dp(40), dp(20), dp(20));

        TextView title = new TextView(this);
        title.setText("DSH 启动器");
        title.setTextSize(26);
        title.setTextColor(Color.parseColor("#FFFFFF"));
        root.addView(title);

        TextView sub = new TextView(this);
        sub.setText("DeepSeek Harness · Android");
        sub.setTextSize(12);
        sub.setTextColor(Color.parseColor("#6B6B72"));
        sub.setPadding(0, dp(4), 0, dp(20));
        root.addView(sub);

        status = new TextView(this);
        status.setTextSize(15);
        status.setTextColor(Color.parseColor("#8FD3FF"));
        status.setPadding(dp(16), dp(16), dp(16), dp(16));
        GradientDrawable card = new GradientDrawable();
        card.setColor(Color.parseColor("#1C1C21"));
        card.setCornerRadius(dp(14));
        status.setBackground(card);
        status.setText("检测中…");
        root.addView(status, new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT));

        LinearLayout row1 = new LinearLayout(this);
        row1.setOrientation(LinearLayout.HORIZONTAL);
        row1.setPadding(0, dp(16), 0, 0);
        row1.addView(makeBtn("启动", "#2D6BE4", "#FFFFFF", 1), weight());
        row1.addView(makeBtn("停止", "#2A2A31", "#E0E0E4", 2), weight());
        root.addView(row1);

        LinearLayout row2 = new LinearLayout(this);
        row2.setOrientation(LinearLayout.HORIZONTAL);
        row2.setPadding(0, dp(10), 0, 0);
        row2.addView(makeBtn("打开界面", "#1C1C21", "#8FD3FF", 3), weight());
        row2.addView(makeBtn("复制链接", "#1C1C21", "#9A9AA2", 5), weight());
        root.addView(row2);

        TextView logTitle = new TextView(this);
        logTitle.setText("日志");
        logTitle.setTextSize(12);
        logTitle.setTextColor(Color.parseColor("#6B6B72"));
        logTitle.setPadding(0, dp(22), 0, dp(6));
        root.addView(logTitle);

        ScrollView sv = new ScrollView(this);
        logView = new TextView(this);
        logView.setTextSize(10);
        logView.setTextColor(Color.parseColor("#7D7D85"));
        logView.setTypeface(Typeface.MONOSPACE);
        logView.setText("—");
        sv.addView(logView);
        root.addView(sv, new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f));

        TextView uninstall = new TextView(this);
        uninstall.setText("卸载 DSH");
        uninstall.setTextSize(12);
        uninstall.setTextColor(Color.parseColor("#6B6B72"));
        uninstall.setGravity(android.view.Gravity.CENTER);
        uninstall.setPadding(0, dp(14), 0, dp(8));
        uninstall.setOnClickListener(new UninstallClick(this));
        root.addView(uninstall);

        setContentView(root);
        doRefresh();
    }

    @Override
    protected void onResume() {
        super.onResume();
        doRefresh();
    }

    private int dp(int v) {
        return (int) TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v,
                getResources().getDisplayMetrics());
    }

    private LinearLayout.LayoutParams weight() {
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0,
                LinearLayout.LayoutParams.WRAP_CONTENT, 1f);
        lp.setMargins(dp(4), 0, dp(4), 0);
        return lp;
    }

    private Button makeBtn(String text, String bg, String fg, final int action) {
        Button btn = new Button(this);
        btn.setText(text);
        btn.setTextSize(14);
        btn.setTextColor(Color.parseColor(fg));
        btn.setAllCaps(false);
        GradientDrawable g = new GradientDrawable();
        g.setColor(Color.parseColor(bg));
        g.setCornerRadius(dp(12));
        btn.setBackground(g);
        btn.setPadding(0, dp(13), 0, dp(13));
        btn.setOnClickListener(new ButtonAction(this, action));
        return btn;
    }

    void runAction(int action) {
        switch (action) {
            case 1: doStart(); break;
            case 2: doStop(); break;
            case 3: doOpen(); break;
            case 4: doRefresh(); break;
            case 5: doCopy(); break;
            default: break;
        }
    }

    void setStatusText(String s) {
        status.setText(s);
    }

    void setLogText(String s) {
        logView.setText(s == null || s.isEmpty() ? "—" : s);
        View parent = (View) logView.getParent();
        if (parent instanceof ScrollView) {
            ((ScrollView) parent).fullScroll(View.FOCUS_DOWN);
        }
    }

    void setStatus(final String s) {
        ui.post(new StatusTask(this, s));
    }

    void setLog(final String s) {
        ui.post(new LogTask(this, s));
    }

    void appendLog(final String s) {
        ui.post(new AppendTask(this, s));
    }

    void appendLogText(String s) {
        String cur = logView.getText().toString();
        if ("—".equals(cur)) cur = "";
        logView.setText(cur + s + "\n");
    }

    /** 控制服务的共享 token，由安装脚本以 root 写进应用私有目录。 */
    String ctlToken() {
        try {
            java.io.File f = new java.io.File(getFilesDir(), "control.token");
            if (!f.exists()) return "";
            java.io.BufferedReader r = new java.io.BufferedReader(
                    new java.io.InputStreamReader(new java.io.FileInputStream(f), "UTF-8"));
            StringBuilder sb = new StringBuilder();
            String line;
            while ((line = r.readLine()) != null) sb.append(line);
            r.close();
            return sb.toString().trim();
        } catch (Exception e) {
            return "";
        }
    }

    /** 调本机 root 控制服务（127.0.0.1:63616），返回原始 JSON 文本。 */
    String api(String path) {
        HttpURLConnection c = null;
        try {
            c = (HttpURLConnection) new URL("http://127.0.0.1:" + CTRL_PORT + path).openConnection();
            c.setConnectTimeout(4000);
            c.setReadTimeout(150000);
            c.setRequestMethod("GET");
            c.setUseCaches(false);
            String tok = ctlToken();
            if (tok.length() > 0) c.setRequestProperty("X-DSH-Token", tok);
            int code = c.getResponseCode();
            InputStream in = code >= 400 ? c.getErrorStream() : c.getInputStream();
            if (in == null) return "ERR HTTP " + code;
            ByteArrayOutputStream bo = new ByteArrayOutputStream();
            byte[] buf = new byte[4096];
            int n;
            while ((n = in.read(buf)) > 0) bo.write(buf, 0, n);
            in.close();
            return new String(bo.toByteArray(), "UTF-8");
        } catch (Exception e) {
            return "ERR " + e.getClass().getSimpleName() + ": " + e.getMessage();
        } finally {
            if (c != null) c.disconnect();
        }
    }

    /** 从扁平 JSON 里取字符串字段（够用即可，不引第三方库）。 */
    static String jsonStr(String json, String key) {
        if (json == null) return "";
        String k = "\"" + key + "\":\"";
        int i = json.indexOf(k);
        if (i < 0) return "";
        int s = i + k.length();
        StringBuilder sb = new StringBuilder();
        for (int p = s; p < json.length(); p++) {
            char ch = json.charAt(p);
            if (ch == '\\' && p + 1 < json.length()) {
                char nx = json.charAt(p + 1);
                if (nx == 'n') { sb.append('\n'); p++; continue; }
                if (nx == 't') { sb.append('\t'); p++; continue; }
                if (nx == '"' || nx == '\\') { sb.append(nx); p++; continue; }
                sb.append(nx);
                p++;
                continue;
            }
            if (ch == '"') break;
            sb.append(ch);
        }
        return sb.toString();
    }

    static boolean jsonBool(String json, String key) {
        if (json == null) return false;
        String k = "\"" + key + "\":";
        int i = json.indexOf(k);
        if (i < 0) return false;
        return json.startsWith("true", i + k.length());
    }

    boolean portOpen(int p) {
        Socket s = new Socket();
        try {
            s.connect(new InetSocketAddress("127.0.0.1", p), 1200);
            return true;
        } catch (Exception e) {
            return false;
        } finally {
            try { s.close(); } catch (Exception ignored) { }
        }
    }

    /**
     * 当前可用的 web 地址（含 token）；/url 拿不到就退回 /status。
     * 控制服务离线但 63615 在监听时，退回不带 token 的裸地址——
     * 会话 cookie 已存在时页面照样能用，总比「打不开」强。
     */
    String readUrl() {
        String j = api("/url");
        String u = jsonStr(j, "url");
        if (!u.startsWith("http")) {
            j = api("/status");
            u = jsonStr(j, "url");
        }
        if (u.startsWith("http")) return u;
        if (portOpen(DEFAULT_PORT)) return "http://127.0.0.1:" + DEFAULT_PORT + "/";
        return "";
    }

    /** 控制服务是否在线。 */
    boolean controlOnline() {
        return portOpen(CTRL_PORT);
    }

    private void doRefresh() {
        new Thread(new RefreshTask(this)).start();
    }

    private void doStart() {
        setStatus("启动中…\n首次约 10-20 秒");
        new Thread(new StartTask(this)).start();
    }

    private void doStop() {
        setStatus("停止中…");
        new Thread(new StopTask(this)).start();
    }

    private void doOpen() {
        new Thread(new OpenTask(this)).start();
    }

    private void doCopy() {
        new Thread(new CopyTask(this)).start();
    }

    /** 主线程：写剪贴板并提示。 */
    void copyToClipboard(String url) {
        ui.post(new ClipTask(this, url));
    }

    void applyClipboard(String url) {
        try {
            ClipboardManager cm = (ClipboardManager) getSystemService(CLIPBOARD_SERVICE);
            cm.setPrimaryClip(ClipData.newPlainText("DSH", url));
        } catch (Exception e) {
            appendLogText("复制失败: " + e.getMessage());
        }
    }

    void launchUrl(String url) {
        ui.post(new LaunchTask(this, url));
    }

    void launchUrlNow(String url) {
        try {
            Intent i = new Intent(this, WebActivity.class);
            i.putExtra("url", url);
            startActivity(i);
        } catch (Exception e) {
            appendLog("打开失败: " + e.getMessage());
        }
    }

    int getPort() { return port; }

    static String tail(String path, int n) {
        return "tail -n " + n + " " + path + " 2>/dev/null";
    }
}
