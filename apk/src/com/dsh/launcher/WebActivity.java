package com.dsh.launcher;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.graphics.Bitmap;
import android.content.res.Configuration;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Message;
import android.util.Log;
import android.view.View;
import android.view.ViewGroup;
import android.webkit.CookieManager;
import android.webkit.RenderProcessGoneDetail;
import android.webkit.ValueCallback;
import android.webkit.WebChromeClient;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.webkit.MimeTypeMap;
import android.widget.LinearLayout;
import android.widget.Toast;

import java.util.LinkedHashSet;
import java.util.Locale;
import java.util.Set;

/**
 * 内置 WebView 打开 DSH 界面。
 * 支持 window.open / target=_blank 弹窗（登录页走这里）、外部 scheme 跳转；
 * 渲染进程挂掉时自动重载一次，再挂就退回系统浏览器。
 */
public class WebActivity extends Activity {

    static final String TAG = "DSHWEB";
    private static final int PICK_FILES = 100;

    private ValueCallback<Uri[]> fileSelection;
    WebView web;
    private LinearLayout root;
    private String entryUrl;
    private boolean rendererLost;

    static boolean isHttp(String u) {
        return u != null && (u.startsWith("http://") || u.startsWith("https://"));
    }

    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        String url = getIntent() == null ? null : getIntent().getStringExtra("url");
        if (url == null || !url.startsWith("http")) {
            url = "http://127.0.0.1:" + MainActivity.DEFAULT_PORT + "/";
        }
        entryUrl = url;

        root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.KITKAT) {
            WebView.setWebContentsDebuggingEnabled(true);
        }

        web = new WebView(this);
        WebSettings s = web.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        s.setDatabaseEnabled(true);
        s.setAllowFileAccess(false);
        s.setAllowContentAccess(false);
        s.setCacheMode(WebSettings.LOAD_DEFAULT);
        s.setUseWideViewPort(true);
        s.setLoadWithOverviewMode(true);
        s.setSupportZoom(false);
        s.setMixedContentMode(WebSettings.MIXED_CONTENT_ALWAYS_ALLOW);
        s.setSupportMultipleWindows(true);
        s.setJavaScriptCanOpenWindowsAutomatically(true);
        s.setMediaPlaybackRequiresUserGesture(false);
        s.setUserAgentString(s.getUserAgentString() + " DSHLauncher/1.0");

        CookieManager cm = CookieManager.getInstance();
        cm.setAcceptCookie(true);
        cm.setAcceptThirdPartyCookies(web, true);

        web.setWebViewClient(new WebClient(this));
        web.setWebChromeClient(new ChromeClient(this));
        web.setOnLongClickListener(new LongClick(this));
        applyColors();
        web.loadUrl(url);

        root.addView(web, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f));
        setContentView(root);
        web.postDelayed(new UrlWatch(this), 8000L);
    }

    @Override
    public void onConfigurationChanged(Configuration configuration) {
        super.onConfigurationChanged(configuration);
        applyColors();
    }

    private void applyColors() {
        LauncherUi.page(this, root);
        web.setBackgroundColor(getColor(R.color.page));
    }

    /** 每次回到前台都对齐一次 token：服务重启后旧页面会 401（表现为「连接异常」）。 */
    @Override
    protected void onResume() {
        super.onResume();
        new UrlRefresh(this).start();
    }

    /** 拿到控制服务里的最新 token URL，跟当前页不同就重载。 */
    void applyFreshUrl(String fresh) {
        if (web == null || fresh == null || !isHttp(fresh)) {
            return;
        }
        if (fresh.equals(entryUrl)) {
            return;
        }
        Log.i(TAG, "Web session address changed, reloading");
        entryUrl = fresh;
        web.loadUrl(fresh);
    }

    static String fetchUrl(Activity a) {
        return MainActivity.urlFromResponse(MainActivity.api(a, "/url"));
    }

    void openExternal(String url) {
        if (url == null || url.startsWith("about:")) {
            return;
        }
        try {
            Intent i = new Intent(Intent.ACTION_VIEW, Uri.parse(url));
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            startActivity(i);
        } catch (Exception ignored) {
        }
    }

    void loadMain(String url) {
        if (web != null && isHttp(url)) {
            web.loadUrl(url);
        }
    }

    /** 渲染进程挂掉：先重载一次，再挂就交给系统浏览器。 */
    void onRendererGone() {
        if (!rendererLost) {
            rendererLost = true;
            Log.i(TAG, "renderer gone, reloading");
            Toast.makeText(this, "页面渲染进程重启，正在重新载入…", Toast.LENGTH_SHORT).show();
            if (web != null) {
                web.loadUrl(entryUrl);
            }
            return;
        }
        Log.i(TAG, "renderer gone twice, fallback to browser");
        Toast.makeText(this, "内置浏览器反复崩溃，改用系统浏览器打开", Toast.LENGTH_LONG).show();
        openExternal(entryUrl);
        finish();
    }

    @Override
    public void onBackPressed() {
        if (web != null && web.canGoBack()) {
            web.goBack();
            return;
        }
        super.onBackPressed();
    }

    private void chooseFiles(ValueCallback<Uri[]> callback, WebChromeClient.FileChooserParams params) {
        if (fileSelection != null) {
            callback.onReceiveValue(null);
            return;
        }

        Set<String> types = new LinkedHashSet<>();
        for (String accept : params.getAcceptTypes()) {
            for (String value : accept.split(",")) {
                String type = value.trim().toLowerCase(Locale.ROOT);
                if (type.startsWith(".")) {
                    type = MimeTypeMap.getSingleton().getMimeTypeFromExtension(type.substring(1));
                }
                if (type != null && type.contains("/")) {
                    types.add(type);
                }
            }
        }
        Intent picker = new Intent(Intent.ACTION_OPEN_DOCUMENT);
        picker.addCategory(Intent.CATEGORY_OPENABLE);
        picker.setType(types.size() == 1 ? types.iterator().next() : "*/*");
        if (types.size() > 1 && !types.contains("*/*")) {
            picker.putExtra(Intent.EXTRA_MIME_TYPES, types.toArray(new String[0]));
        }
        picker.putExtra(Intent.EXTRA_ALLOW_MULTIPLE,
                params.getMode() == WebChromeClient.FileChooserParams.MODE_OPEN_MULTIPLE);
        fileSelection = callback;
        try {
            startActivityForResult(picker, PICK_FILES);
        } catch (ActivityNotFoundException | SecurityException e) {
            finishFileSelection(null);
            Toast.makeText(this, "无法打开系统文件选择器", Toast.LENGTH_SHORT).show();
        }
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        super.onActivityResult(requestCode, resultCode, data);
        if (requestCode != PICK_FILES || fileSelection == null) {
            return;
        }
        Set<Uri> files = new LinkedHashSet<>();
        if (resultCode == RESULT_OK && data != null) {
            if (data.getClipData() != null) {
                for (int i = 0; i < data.getClipData().getItemCount(); i++) {
                    addDocument(files, data.getClipData().getItemAt(i).getUri());
                }
            } else {
                addDocument(files, data.getData());
            }
        }
        finishFileSelection(files.isEmpty() ? null : files.toArray(new Uri[0]));
    }

    private static void addDocument(Set<Uri> files, Uri uri) {
        if (uri != null && "content".equals(uri.getScheme())) {
            files.add(uri);
        }
    }

    private void finishFileSelection(Uri[] files) {
        ValueCallback<Uri[]> callback = fileSelection;
        fileSelection = null;
        if (callback != null) {
            callback.onReceiveValue(files);
        }
    }

    @Override
    protected void onDestroy() {
        finishFileSelection(null);
        if (web != null) {
            web.stopLoading();
            web.loadUrl("about:blank");
            web.destroy();
            web = null;
        }
        super.onDestroy();
    }

    /** 主窗口：http(s) 留在 WebView，其余 scheme 交给系统。 */
    public static class WebClient extends WebViewClient {
        private final WebActivity act;

        public WebClient(WebActivity a) {
            act = a;
        }

        @Override
        public boolean shouldOverrideUrlLoading(WebView v, String url) {
            if (isHttp(url)) {
                return false;
            }
            act.openExternal(url);
            return true;
        }

        @Override
        public boolean onRenderProcessGone(WebView v, RenderProcessGoneDetail d) {
            act.onRendererGone();
            return true;
        }
    }

    /** 长按页面：用系统浏览器打开当前地址。 */
    public static class LongClick implements View.OnLongClickListener {
        private final WebActivity act;

        public LongClick(WebActivity a) {
            act = a;
        }

        @Override
        public boolean onLongClick(View v) {
            String u = act.web == null ? null : act.web.getUrl();
            act.openExternal(u == null ? act.entryUrl : u);
            return true;
        }
    }

    /** 拦截 window.open：把弹窗地址接回主 WebView，避免白屏。 */
    public static class ChromeClient extends WebChromeClient {
        private final WebActivity act;

        public ChromeClient(WebActivity a) {
            act = a;
        }

        @Override
        public boolean onShowFileChooser(WebView view, ValueCallback<Uri[]> callback,
                                         FileChooserParams params) {
            act.chooseFiles(callback, params);
            return true;
        }

        @Override
        public boolean onCreateWindow(WebView view, boolean isDialog,
                                      boolean isUserGesture, Message resultMsg) {
            WebView tmp = new WebView(act);
            tmp.getSettings().setJavaScriptEnabled(true);
            tmp.setWebViewClient(new PopupClient(act, tmp));
            WebView.WebViewTransport t = (WebView.WebViewTransport) resultMsg.obj;
            t.setWebView(tmp);
            resultMsg.sendToTarget();
            return true;
        }

        @Override
        public boolean onConsoleMessage(android.webkit.ConsoleMessage m) {
            Log.i(TAG, "console " + m.messageLevel() + ": " + m.message()
                    + " @" + m.sourceId() + ":" + m.lineNumber());
            return true;
        }
    }

    /** 弹窗 WebView 的第一次跳转：接回主窗口。 */
    public static class PopupClient extends WebViewClient {
        private final WebActivity act;
        private final WebView host;

        public PopupClient(WebActivity a, WebView h) {
            act = a;
            host = h;
        }

        private boolean route(String url) {
            if (url == null || url.startsWith("about:")) {
                return true;
            }
            if (isHttp(url)) {
                act.loadMain(url);
            } else {
                act.openExternal(url);
            }
            try {
                host.stopLoading();
            } catch (Exception ignored) {
            }
            return true;
        }

        @Override
        public boolean shouldOverrideUrlLoading(WebView v, String url) {
            return route(url);
        }

        @Override
        public void onPageStarted(WebView v, String url, Bitmap f) {
            route(url);
        }
    }
}

/** 后台拉一次最新 token URL。 */
class UrlRefresh extends Thread {
    private final WebActivity act;

    UrlRefresh(WebActivity a) {
        act = a;
    }

    public void run() {
        String u = WebActivity.fetchUrl(act);
        if (u != null && u.length() > 0) {
            act.runOnUiThread(new ReloadPost(act, u));
        }
    }
}

/** 切回主线程执行重载。 */
class ReloadPost implements Runnable {
    private final WebActivity act;
    private final String url;

    ReloadPost(WebActivity a, String u) {
        act = a;
        url = u;
    }

    public void run() {
        act.applyFreshUrl(url);
    }
}

/** 前台期间每 30 秒对齐一次 token，服务重启后自动换新页面。 */
class UrlWatch implements Runnable {
    private final WebActivity act;

    UrlWatch(WebActivity a) {
        act = a;
    }

    public void run() {
        if (act.isFinishing() || act.isDestroyed()) {
            return;
        }
        new UrlRefresh(act).start();
        act.web.postDelayed(new UrlWatch(act), 30000L);
    }
}