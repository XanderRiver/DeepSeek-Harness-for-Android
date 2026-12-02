package com.dsh.launcher;

import android.app.Activity;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.net.Uri;
import android.os.Bundle;
import android.os.Message;
import android.view.ViewGroup;
import android.webkit.WebChromeClient;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.LinearLayout;

/**
 * 内置 WebView 打开 DSH 界面。
 * 支持 window.open / target=_blank 弹窗（登录页走这里），以及外部 scheme 跳转。
 */
public class WebActivity extends Activity {

    private WebView web;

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

        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setBackgroundColor(Color.parseColor("#121214"));

        web = new WebView(this);
        WebSettings s = web.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        s.setDatabaseEnabled(true);
        s.setAllowFileAccess(false);
        s.setAllowContentAccess(false);
        s.setCacheMode(WebSettings.LOAD_NO_CACHE);
        s.setUseWideViewPort(true);
        s.setLoadWithOverviewMode(true);
        s.setSupportZoom(false);
        s.setMixedContentMode(WebSettings.MIXED_CONTENT_ALWAYS_ALLOW);
        s.setSupportMultipleWindows(true);
        s.setJavaScriptCanOpenWindowsAutomatically(true);
        s.setMediaPlaybackRequiresUserGesture(false);
        s.setUserAgentString(s.getUserAgentString() + " DSHLauncher/1.0");

        web.setWebViewClient(new WebClient(this));
        web.setWebChromeClient(new ChromeClient(this));
        web.setBackgroundColor(Color.parseColor("#121214"));
        web.loadUrl(url);

        root.addView(web, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f));
        setContentView(root);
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

    @Override
    public void onBackPressed() {
        if (web != null && web.canGoBack()) {
            web.goBack();
            return;
        }
        super.onBackPressed();
    }

    @Override
    protected void onDestroy() {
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
    }

    /** 拦截 window.open：把弹窗地址接回主 WebView，避免白屏。 */
    public static class ChromeClient extends WebChromeClient {
        private final WebActivity act;

        public ChromeClient(WebActivity a) {
            act = a;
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
