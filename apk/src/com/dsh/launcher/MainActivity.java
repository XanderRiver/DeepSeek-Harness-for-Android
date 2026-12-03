package com.dsh.launcher;

import android.app.Activity;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Intent;
import android.content.res.Configuration;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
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

import org.json.JSONException;
import org.json.JSONObject;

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

        buildUi("检测中…", "—");
    }

    @Override
    public void onConfigurationChanged(Configuration configuration) {
        super.onConfigurationChanged(configuration);
        CharSequence currentStatus = status.getText();
        CharSequence currentLog = logView.getText();
        ScrollView scroll = (ScrollView) logView.getParent();
        int scrollY = scroll.getScrollY();
        buildUi(currentStatus, currentLog);
        ScrollView updatedScroll = (ScrollView) logView.getParent();
        updatedScroll.post(new RestoreScroll(updatedScroll, scrollY));
    }

    private static final class RestoreScroll implements Runnable {
        private final ScrollView scroll;
        private final int position;

        RestoreScroll(ScrollView scroll, int position) {
            this.scroll = scroll;
            this.position = position;
        }

        @Override
        public void run() {
            scroll.scrollTo(0, position);
        }
    }

    private void buildUi(CharSequence currentStatus, CharSequence currentLog) {
        LinearLayout root = LauncherUi.content(this);
        LauncherUi.page(this, root);

        TextView title = LauncherUi.text(this, "DSH 启动器", 26);
        title.setTextColor(getColor(R.color.text));
        root.addView(title);

        TextView sub = LauncherUi.text(this, "DeepSeek Harness · Android", 12);
        sub.setTextColor(getColor(R.color.muted));
        sub.setPadding(0, dp(4), 0, dp(20));
        root.addView(sub);

        status = LauncherUi.text(this, currentStatus, 15);
        status.setTextColor(getColor(R.color.accent));
        LauncherUi.statusCard(status);
        root.addView(status, new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT));

        LinearLayout row1 = new LinearLayout(this);
        row1.setPadding(0, dp(16), 0, 0);
        row1.addView(makeBtn("启动", R.color.primary, R.color.on_primary, 1), weight());
        row1.addView(makeBtn("停止", R.color.secondary_surface, R.color.text, 2), weight());
        root.addView(row1);

        LinearLayout row2 = new LinearLayout(this);
        row2.setPadding(0, dp(10), 0, 0);
        row2.addView(makeBtn("打开界面", R.color.surface, R.color.accent, 3), weight());
        row2.addView(makeBtn("复制链接", R.color.surface, R.color.muted, 5), weight());
        root.addView(row2);

        TextView logTitle = LauncherUi.text(this, "日志", 12);
        logTitle.setTextColor(getColor(R.color.muted));
        logTitle.setPadding(0, dp(22), 0, dp(6));
        root.addView(logTitle);

        ScrollView scroll = new ScrollView(this);
        logView = LauncherUi.logText(this, currentLog);
        LauncherUi.logCard(scroll, logView);
        scroll.addView(logView);
        root.addView(scroll, new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f));

        TextView uninstall = LauncherUi.text(this, "卸载 DSH", 12);
        uninstall.setTextColor(getColor(R.color.muted));
        uninstall.setGravity(Gravity.CENTER);
        uninstall.setMinHeight(dp(48));
        uninstall.setOnClickListener(new UninstallClick(this));
        root.addView(uninstall);

        setContentView(root);
    }

    @Override
    protected void onResume() {
        super.onResume();
        doRefresh();
    }

    private int dp(int value) {
        return LauncherUi.dp(this, value);
    }

    private LinearLayout.LayoutParams weight() {
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0,
                LinearLayout.LayoutParams.WRAP_CONTENT, 1f);
        lp.setMargins(dp(4), 0, dp(4), 0);
        return lp;
    }

    private Button makeBtn(String text, int background, int foreground, int action) {
        Button button = LauncherUi.button(this, text);
        LauncherUi.buttonColors(button, background, foreground);
        button.setOnClickListener(new ButtonAction(this, action));
        return button;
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
    static String ctlToken(Activity activity) {
        try {
            java.io.File f = new java.io.File(activity.getFilesDir(), "control.token");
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

    String api(String path) {
        return api(this, path);
    }

    /** 调本机控制服务，启动和停止请求等待服务操作结束。 */
    static String api(Activity activity, String path) {
        HttpURLConnection c = null;
        try {
            c = (HttpURLConnection) new URL("http://127.0.0.1:" + CTRL_PORT + path).openConnection();
            c.setConnectTimeout(4000);
            c.setReadTimeout("/start".equals(path) || "/stop".equals(path) ? 90000 : 4000);
            c.setInstanceFollowRedirects(false);
            c.setRequestMethod("GET");
            c.setUseCaches(false);
            String tok = ctlToken(activity);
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

    static String jsonStr(String json, String key) {
        try {
            return new JSONObject(json).optString(key, "");
        } catch (JSONException e) {
            return "";
        }
    }

    static boolean jsonBool(String json, String key, boolean fallback) {
        try {
            return new JSONObject(json).optBoolean(key, fallback);
        } catch (JSONException e) {
            return fallback;
        }
    }

    static String webBase() {
        return "http://127.0.0.1:" + DEFAULT_PORT + "/";
    }

    static String urlFromResponse(String response) {
        String url = jsonStr(response, "url");
        if (url.isEmpty()) url = response.trim();
        return url.startsWith(webBase()) ? url : "";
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
        String response = api("/url");
        String url = urlFromResponse(response);
        if (!url.isEmpty() || response.contains("unauthorized")) return url;
        url = urlFromResponse(api("/status"));
        if (!url.isEmpty()) return url;
        return portOpen(DEFAULT_PORT) ? webBase() : "";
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
