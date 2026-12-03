package com.dsh.launcher;

import android.content.Intent;
import android.view.View;

/** 启动器右下角「卸载 DSH」：打开安装/卸载面板（panel 模式）。 */
final class UninstallClick implements View.OnClickListener {

    private final MainActivity act;

    UninstallClick(MainActivity act) {
        this.act = act;
    }

    public void onClick(View v) {
        Intent i = new Intent(act, InstallerActivity.class);
        i.putExtra("panel", true);
        act.startActivity(i);
    }
}

/** 按钮点击 -> 转发到 Activity。命名类，避免匿名内部类。 */
final class ButtonAction implements View.OnClickListener {

    private final MainActivity act;
    private final int action;

    ButtonAction(MainActivity act, int action) {
        this.act = act;
        this.action = action;
    }

    public void onClick(View v) {
        act.runAction(action);
    }
}

/** UI 线程：设置状态文本。 */
final class StatusTask implements Runnable {

    private final MainActivity act;
    private final String text;

    StatusTask(MainActivity act, String text) {
        this.act = act;
        this.text = text;
    }

    public void run() {
        act.setStatusText(text);
    }
}

/** UI 线程：整体替换日志。 */
final class LogTask implements Runnable {

    private final MainActivity act;
    private final String text;

    LogTask(MainActivity act, String text) {
        this.act = act;
        this.text = text;
    }

    public void run() {
        act.setLogText(text);
    }
}

/** UI 线程：追加一行日志。 */
final class AppendTask implements Runnable {

    private final MainActivity act;
    private final String text;

    AppendTask(MainActivity act, String text) {
        this.act = act;
        this.text = text;
    }

    public void run() {
        act.appendLogText(text);
    }
}

/** UI 线程：打开 URL。 */
final class LaunchTask implements Runnable {

    private final MainActivity act;
    private final String url;

    LaunchTask(MainActivity act, String url) {
        this.act = act;
        this.url = url;
    }

    public void run() {
        act.launchUrlNow(url);
    }
}

/** 后台：问控制服务要状态。 */
final class RefreshTask implements Runnable {

    private final MainActivity act;

    RefreshTask(MainActivity act) {
        this.act = act;
    }

    public void run() {
        int p = act.getPort();
        if (!act.controlOnline()) {
            if (act.portOpen(p)) {
                act.setStatus("● DSH 在运行（控制服务未启动）\n端口 " + p
                        + "\n此时只能「打开界面」，无法启停\n恢复控制服务：\nsu -c 'sh /data/local/tmp/start-control.sh'");
            } else {
                act.setStatus("⚠ 控制服务未运行\n端口 " + MainActivity.CTRL_PORT + " 无响应\n"
                        + "请重装一次安装器，或执行：\nsh /data/local/dsh/bin/start-control.sh");
            }
            act.setLog("控制服务离线，无法读取 DSH 状态。");
            return;
        }
        String j = act.api("/status");
        if (j != null && j.contains("unauthorized")) {
            act.setStatus("⚠ 控制服务拒绝访问\n凭据缺失或不匹配\n请点底部「卸载 DSH」旁边的"
                    + "「重新安装（修复）」重建一次");
            act.setLog(j);
            return;
        }
        String error = MainActivity.jsonStr(j, "error");
        if (!error.isEmpty() || j.startsWith("ERR ")) {
            act.setStatus("⚠ 无法读取 DSH 状态");
            act.setLog(error.isEmpty() ? j : error);
            return;
        }
        boolean up = MainActivity.jsonBool(j, "running", act.portOpen(p));
        act.setStatus(up ? "● 运行中\n端口 " + p : "○ 未运行\n端口 " + p + " 无响应");
        act.setLog(up ? "DSH Web 已就绪。" : "DSH Web 已停止。");
    }
}

/** 后台：让控制服务启动 DSH。 */
final class StartTask implements Runnable {

    private final MainActivity act;

    StartTask(MainActivity act) {
        this.act = act;
    }

    public void run() {
        int p = act.getPort();
        long t0 = System.currentTimeMillis();
        String j = act.api("/start");
        if (j != null && j.contains("unauthorized")) {
            act.setStatus("✕ 控制服务拒绝访问\n凭据缺失或不匹配\n请「重新安装（修复）」");
            act.setLog(j);
            return;
        }
        boolean up = MainActivity.jsonBool(j, "ok", "starting".equals(j) && act.portOpen(p));
        long dt = (System.currentTimeMillis() - t0) / 1000L;
        if (up) {
            act.setStatus("● 已启动 · " + dt + "s");
            act.setLog("DSH Web 已就绪。");
        } else {
            act.setStatus("✕ 启动失败 · " + dt + "s\n看下方日志");
            String log = act.api("/log");
            act.setLog(log.isEmpty() || log.startsWith("ERR ") ? j : log);
        }
    }
}

/** 后台：让控制服务停止 DSH。 */
final class StopTask implements Runnable {

    private final MainActivity act;

    StopTask(MainActivity act) {
        this.act = act;
    }

    public void run() {
        int p = act.getPort();
        String j = act.api("/stop");
        if (j != null && j.contains("unauthorized")) {
            act.setStatus("✕ 控制服务拒绝访问\n凭据缺失或不匹配\n请「重新安装（修复）」");
            act.setLog(j);
            return;
        }
        boolean up = act.portOpen(p);
        boolean stopped = MainActivity.jsonBool(j, "ok", "stopping".equals(j) && !up);
        act.setStatus(stopped ? "○ 已停止" : up ? "⚠ 仍在运行\n端口 " + p + " 仍有响应" : "⚠ 停止请求失败");
        act.setLog(stopped ? "DSH Web 已停止。" : j);
    }
}

/** 后台：取 URL 并打开。 */
final class OpenTask implements Runnable {

    private final MainActivity act;

    OpenTask(MainActivity act) {
        this.act = act;
    }

    public void run() {
        String url = act.readUrl();
        if (url.isEmpty()) {
            act.setStatus("✕ 没有可用 token\n先点「启动」再试");
            act.setLog("open: /url 与 /status 都没取到 URL");
            return;
        }
        act.appendLog("正在打开 DSH Web 界面。");
        act.launchUrl(url);
    }
}

/** 后台：取 URL 复制到剪贴板。 */
final class CopyTask implements Runnable {

    private final MainActivity act;

    CopyTask(MainActivity act) {
        this.act = act;
    }

    public void run() {
        String url = act.readUrl();
        if (url.isEmpty()) {
            act.setStatus("✕ 没有可用 token\n先点「启动」再试");
            act.setLog("copy: /url 与 /status 都没取到 URL");
            return;
        }
        act.copyToClipboard(url);
        act.setStatus("● 运行中\n链接已复制");
        act.setLog("已复制 DSH Web 链接。");
    }
}

/** UI 线程：写剪贴板 + Toast。 */
final class ClipTask implements Runnable {

    private final MainActivity act;
    private final String url;

    ClipTask(MainActivity act, String url) {
        this.act = act;
        this.url = url;
    }

    public void run() {
        act.applyClipboard(url);
        android.widget.Toast.makeText(act, "链接已复制到剪贴板",
                android.widget.Toast.LENGTH_SHORT).show();
    }
}
