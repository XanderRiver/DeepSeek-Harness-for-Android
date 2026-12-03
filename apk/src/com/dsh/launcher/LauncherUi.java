package com.dsh.launcher;

import android.app.Activity;
import android.app.Dialog;
import android.content.Context;
import android.content.DialogInterface;
import android.content.res.ColorStateList;
import android.content.res.Configuration;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.ColorDrawable;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.os.Build;
import android.view.View;
import android.view.ViewGroup;
import android.view.Window;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

final class LauncherUi {
    private LauncherUi() {}

    static int dp(Context context, int value) {
        return Math.round(value * context.getResources().getDisplayMetrics().density);
    }

    static void page(Activity activity, View root) {
        int background = activity.getColor(R.color.page);
        root.setBackgroundColor(background);
        Window window = activity.getWindow();
        window.setBackgroundDrawableResource(R.color.page);
        window.setStatusBarColor(background);
        window.setNavigationBarColor(background);
        if (Build.VERSION.SDK_INT >= 28) {
            window.setNavigationBarDividerColor(background);
        }
        boolean dark = (activity.getResources().getConfiguration().uiMode
                & Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES;
        int lightBars = View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR | View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR;
        View decor = window.getDecorView();
        int flags = decor.getSystemUiVisibility();
        decor.setSystemUiVisibility(dark ? flags & ~lightBars : flags | lightBars);
    }

    static LinearLayout content(Context context) {
        LinearLayout root = new LinearLayout(context);
        root.setOrientation(LinearLayout.VERTICAL);
        int inset = dp(context, 20);
        root.setPadding(inset, dp(context, 40), inset, inset);
        return root;
    }

    static TextView text(Context context, CharSequence label, int size) {
        TextView view = new TextView(context);
        view.setText(label);
        view.setTextSize(size);
        return view;
    }

    static void statusCard(TextView view) {
        int inset = dp(view.getContext(), 16);
        view.setBackground(rounded(view.getContext(), R.color.surface, 14));
        view.setPadding(inset, inset, inset, inset);
    }

    static void logCard(ScrollView scroll, TextView log) {
        Context context = log.getContext();
        int inset = dp(context, 12);
        scroll.setBackground(rounded(context, R.color.surface, 14));
        log.setTextColor(context.getColor(R.color.muted));
        log.setPadding(inset, inset, inset, inset);
    }

    static TextView logText(Context context, CharSequence value) {
        TextView view = text(context, value, 11);
        view.setTypeface(Typeface.MONOSPACE);
        return view;
    }

    static Button button(Context context, CharSequence label) {
        Button button = new Button(context);
        button.setText(label);
        button.setTextSize(14);
        button.setAllCaps(false);
        button.setMinHeight(dp(context, 48));
        button.setStateListAnimator(null);
        return button;
    }

    static void buttonColors(Button button, int background, int foreground) {
        Context context = button.getContext();
        int[][] states = {{-android.R.attr.state_enabled}, {}};
        button.setTextColor(new ColorStateList(states,
                new int[]{context.getColor(R.color.muted), context.getColor(foreground)}));
        GradientDrawable shape = rounded(context, background, 12);
        shape.setColor(new ColorStateList(states,
                new int[]{context.getColor(R.color.secondary_surface), context.getColor(background)}));
        button.setBackground(new RippleDrawable(ColorStateList.valueOf(context.getColor(R.color.ripple)),
                shape, null));
        int inset = dp(context, 12);
        button.setPadding(inset, inset, inset, inset);
    }

    static Dialog confirmation(Activity activity, String title, String message, String action,
                               boolean destructive, DialogInterface.OnClickListener onConfirm) {
        Dialog dialog = new Dialog(activity);
        dialog.requestWindowFeature(Window.FEATURE_NO_TITLE);
        dialog.setCanceledOnTouchOutside(false);

        ScrollView scroll = new ScrollView(activity);
        scroll.setBackground(rounded(activity, R.color.surface, 14));
        LinearLayout card = new LinearLayout(activity);
        card.setOrientation(LinearLayout.VERTICAL);
        int inset = dp(activity, 20);
        card.setPadding(inset, inset, inset, inset);
        scroll.addView(card);

        TextView heading = text(activity, title, 22);
        heading.setTextColor(activity.getColor(R.color.text));
        if (Build.VERSION.SDK_INT >= 28) {
            heading.setAccessibilityHeading(true);
        }
        card.addView(heading);
        TextView body = text(activity, message, 15);
        body.setTextColor(activity.getColor(R.color.muted));
        body.setPadding(0, dp(activity, 12), 0, dp(activity, 20));
        card.addView(body);

        LinearLayout actions = new LinearLayout(activity);
        Button cancel = button(activity, "取消");
        buttonColors(cancel, R.color.secondary_surface, R.color.text);
        cancel.setOnClickListener(new ConfirmationClick(dialog, null));
        actions.addView(cancel, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        Button confirm = button(activity, action);
        buttonColors(confirm, destructive ? R.color.danger_surface : R.color.primary,
                destructive ? R.color.danger : R.color.on_primary);
        confirm.setOnClickListener(new ConfirmationClick(dialog, onConfirm));
        LinearLayout.LayoutParams confirmSize = new LinearLayout.LayoutParams(
                0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
        confirmSize.setMarginStart(dp(activity, 8));
        actions.addView(confirm, confirmSize);
        card.addView(actions);

        dialog.setContentView(scroll);
        dialog.setTitle(title);
        Window window = dialog.getWindow();
        window.setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));
        int screenWidth = activity.getResources().getConfiguration().screenWidthDp;
        int width = Math.min(440, screenWidth > 40 ? screenWidth - 40 : 440);
        window.setLayout(dp(activity, width), ViewGroup.LayoutParams.WRAP_CONTENT);
        return dialog;
    }

    private static final class ConfirmationClick implements View.OnClickListener {
        private final Dialog dialog;
        private final DialogInterface.OnClickListener onConfirm;

        ConfirmationClick(Dialog dialog, DialogInterface.OnClickListener onConfirm) {
            this.dialog = dialog;
            this.onConfirm = onConfirm;
        }

        @Override
        public void onClick(View view) {
            if (!dialog.isShowing()) {
                return;
            }
            dialog.dismiss();
            if (onConfirm != null) {
                onConfirm.onClick(dialog, DialogInterface.BUTTON_POSITIVE);
            }
        }
    }

    private static GradientDrawable rounded(Context context, int color, int radius) {
        GradientDrawable shape = new GradientDrawable();
        shape.setColor(context.getColor(color));
        shape.setCornerRadius(dp(context, radius));
        return shape;
    }
}
