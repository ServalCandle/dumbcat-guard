package com.servalcandle.dumbcat;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.ActivityNotFoundException;
import android.content.ComponentName;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.content.res.Configuration;
import android.graphics.Color;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.text.InputType;
import android.view.View;
import android.view.ViewGroup;
import android.view.Window;
import android.webkit.CookieManager;
import android.webkit.JavascriptInterface;
import android.webkit.JsPromptResult;
import android.webkit.JsResult;
import android.webkit.PermissionRequest;
import android.webkit.RenderProcessGoneDetail;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.ValueCallback;
import android.webkit.WebViewClient;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.Toast;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.net.URL;
import java.net.URLEncoder;
import java.util.List;

public class MainActivity extends Activity {
    private static final String HOST = "127.0.0.1";
    private static final String[] ICON_IDS = {"mint", "pink", "periwinkle", "sky", "butter", "lavender", "emerald"};
    private static final String PREFS = "dumbcat";
    private static final String PREF_ICON = "icon";
    private static final String EXTRA_START_URL = "start_url";
    private static final String HOME = "http://127.0.0.1:8099/";
    // the generic guard module (dumbcat-guard) only ships the lock/guard panel on 8098;
    // when 8099 (box4 main panel) is not there the app falls back to 8098.
    private static final String HOME_LOCK = "http://127.0.0.1:8098/";
    // panel login gate (see /data/adb/panel_auth.conf on the device): the app's WebView is
    // trusted via this key as cookie dc_auth, so the panel never asks for a login inside the app;
    // a browser on the phone (or anywhere) has no cookie and gets the login screen instead.
    // Per-device key: the module generates it at install and writes it into this app's private
    // files dir (files/appkey); the app reads it at launch. APP_KEY is only an optional build-time
    // fallback (empty in public builds); never commit a real key.
    private static final String APP_KEY = "__DC_APPKEY__";
    private String appKey = "";
    private static final String ERR_HTML =
        "<!DOCTYPE html><html><head><meta charset='utf-8'>"
        + "<meta name='viewport' content='width=device-width,initial-scale=1'>"
        + "<style>html,body{margin:0;height:100%;background:var(--surface,#120a14);color:var(--on-surface,#f3e9f1);"
        + "font-family:-apple-system,'PingFang SC','Noto Sans SC',sans-serif}"
        + "body{display:flex;flex-direction:column;align-items:center;justify-content:center;padding:24px;box-sizing:border-box;text-align:center}"
        + "h2{font-size:17px;margin:0 0 10px;color:var(--primary,#ff7ac6)}"
        + "p{font-size:13px;color:var(--on-surface-variant,#b08fa8);line-height:1.6;margin:0 0 18px;max-width:300px}"
        + "button{border:none;border-radius:999px;padding:10px 22px;font-size:14px;font-weight:700;"
        + "color:var(--on-primary,#fff);background:var(--primary,#ff2d95)}"
        + "</style></head><body><h2>Cannot reach the local panel</h2>"
        + "<p>The local panel (127.0.0.1:8099 / 8098) is not responding yet (the module may still be starting). Tap below to retry.</p>"
        + "<button onclick=\"try{window.DumbCat.reload();}catch(e){location.href='/'}\">Retry</button></body></html>";

    private WebView web;
    private FrameLayout root;
    private String barsOverride = "auto";

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        barsOverride = getSharedPreferences(PREFS, MODE_PRIVATE).getString("bars", "auto");
        root = new FrameLayout(this);
        root.setBackgroundColor(getColor(R.color.app_bg));
        web = new WebView(this);
        web.setBackgroundColor(getColor(R.color.app_bg));
        root.addView(web, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        setContentView(root);
        applySystemBars();

        WebSettings s = web.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        s.setDatabaseEnabled(true);
        s.setAllowFileAccess(false);
        s.setAllowContentAccess(false);
        s.setMediaPlaybackRequiresUserGesture(true);
        s.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        s.setSupportZoom(false);
        s.setBuiltInZoomControls(false);
        s.setDisplayZoomControls(false);
        // v1.7: never serve the panel pages from the HTTP cache; busybox httpd sends no Cache-Control
        // and WebView heuristic caching kept showing the old panel UI after server-side updates
        s.setCacheMode(WebSettings.LOAD_NO_CACHE);
        s.setJavaScriptCanOpenWindowsAutomatically(false);
        // target=_blank / window.open -> same WebView (handleUrl decides in-app vs external)
        s.setSupportMultipleWindows(false);

        web.setWebViewClient(new WebViewClient() {
            @Override
            public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                return handleUrl(request.getUrl());
            }

            @Override
            public boolean shouldOverrideUrlLoading(WebView view, String url) {
                return handleUrl(Uri.parse(url));
            }

            @Override
            public void onReceivedError(WebView view, WebResourceRequest request, WebResourceError error) {
                if (request.isForMainFrame()) showErrorPage();
            }

            @Override
            public void onPageCommitVisible(WebView view, String url) {
                injectSystemColors();
            }

            @Override
            public void onPageFinished(WebView view, String url) {
                injectSystemColors();
            }

            @Override
            public boolean onRenderProcessGone(WebView view, RenderProcessGoneDetail detail) {
                // renderer was killed / crashed: rebuild the activity instead of crashing the app
                if (web != null) {
                    web.destroy();
                    web = null;
                }
                if (!isFinishing()) recreate();
                return true;
            }
        });

        web.setWebChromeClient(new WebChromeClient() {
            @Override
            public boolean onJsAlert(WebView view, String url, String message, final JsResult result) {
                if (!canDialog()) { result.cancel(); return true; }
                new AlertDialog.Builder(MainActivity.this)
                        .setMessage(message)
                        .setPositiveButton(android.R.string.ok, (d, w) -> result.confirm())
                        .setOnCancelListener(d -> result.cancel())
                        .show();
                return true;
            }

            @Override
            public boolean onJsConfirm(WebView view, String url, String message, final JsResult result) {
                if (!canDialog()) { result.cancel(); return true; }
                new AlertDialog.Builder(MainActivity.this)
                        .setMessage(message)
                        .setPositiveButton(android.R.string.ok, (d, w) -> result.confirm())
                        .setNegativeButton(android.R.string.cancel, (d, w) -> result.cancel())
                        .setOnCancelListener(d -> result.cancel())
                        .show();
                return true;
            }

            @Override
            public boolean onJsPrompt(WebView view, String url, String message, String defaultValue,
                                      final JsPromptResult result) {
                if (!canDialog()) { result.cancel(); return true; }
                final EditText input = new EditText(MainActivity.this);
                input.setInputType(InputType.TYPE_CLASS_TEXT);
                input.setText(defaultValue == null ? "" : defaultValue);
                new AlertDialog.Builder(MainActivity.this)
                        .setMessage(message)
                        .setView(input)
                        .setPositiveButton(android.R.string.ok, (d, w) -> result.confirm(input.getText().toString()))
                        .setNegativeButton(android.R.string.cancel, (d, w) -> result.cancel())
                        .setOnCancelListener(d -> result.cancel())
                        .show();
                return true;
            }

            @Override
            public boolean onConsoleMessage(android.webkit.ConsoleMessage cm) {
                android.util.Log.d("DumbCat", cm.message() + " @" + cm.sourceId() + ":" + cm.lineNumber());
                return true;
            }

            @Override
            public void onPermissionRequest(final PermissionRequest request) {
                // the local panels never need camera/mic/etc.; deny everything instead of
                // silently granting whatever a page loaded in this WebView asks for
                runOnUiThread(() -> request.deny());
            }
        });

        web.addJavascriptInterface(new IconBridge(), "DumbCat");

        appKey = loadAppKey();
        android.util.Log.d("DumbCat", "panel key loaded: " + (appKey.isEmpty() ? "none" : "len=" + appKey.length()));
        // log the WebView in to both local panels (8099 main, 8098 lock) without a login screen
        try {
            CookieManager cm = CookieManager.getInstance();
            cm.setAcceptCookie(true);
            if (!appKey.isEmpty()) {
                cm.setCookie(HOME, "dc_auth=" + appKey + "; Path=/; Max-Age=31536000");
                cm.flush();
            }
        } catch (Throwable ignored) { }

        if (savedInstanceState == null || web.restoreState(savedInstanceState) == null) {
            String startUrl = getIntent() == null ? null : getIntent().getStringExtra(EXTRA_START_URL);
            if (startUrl != null && (startUrl.startsWith(HOME) || startUrl.startsWith(HOME_LOCK))) web.loadUrl(startUrl);
            else loadHome();
        }
    }

    /** Per-device panel key: read files/appkey (written by the module at install); fall back to the
     *  build-time key if present. Returns "" when the module has not provisioned the app yet. */
    private String loadAppKey() {
        try {
            File f = new File(getFilesDir(), "appkey");
            if (f.isFile() && f.length() > 0 && f.length() <= 128) {
                byte[] buf = new byte[(int) f.length()];
                int n = 0;
                FileInputStream in = new FileInputStream(f);
                try {
                    while (n < buf.length) {
                        int r = in.read(buf, n, buf.length - n);
                        if (r < 0) break;
                        n += r;
                    }
                } finally {
                    in.close();
                }
                String k = new String(buf, 0, n, "UTF-8").trim();
                if (k.matches("[0-9a-fA-F]{16,64}")) return k;
            }
        } catch (Throwable ignored) { }
        return APP_KEY;
    }

    /** Keep window background and system bar colors/icons in sync with the current look.
     *  barsOverride: "auto" = follow system DayNight theme (M3), "dark" = always dark (classic). */
    private void applySystemBars() {
        Window w = getWindow();
        int bg;
        boolean lightIcons;
        if ("dark".equals(barsOverride)) {
            bg = 0xFF120A14;
            lightIcons = false;
        } else if ("light".equals(barsOverride)) {
            bg = 0xFFFFF8F8;
            lightIcons = true;
        } else {
            int dyn = dynamicSurfaceColor();
            bg = dyn != 0 ? dyn : getColor(R.color.app_bg);
            lightIcons = getResources().getBoolean(R.bool.light_bars);
        }
        w.setStatusBarColor(bg);
        w.setNavigationBarColor(bg);
        if (root != null) root.setBackgroundColor(bg);
        if (web != null) web.setBackgroundColor(bg);
        int vis = 0;
        if (lightIcons) {
            vis = View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR | View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR;
        }
        w.getDecorView().setSystemUiVisibility(vis);
    }

    @Override
    public void onConfigurationChanged(Configuration newConfig) {
        super.onConfigurationChanged(newConfig);
        applySystemBars();
        injectSystemColors();
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        if (intent != null && web != null) {
            String u = intent.getStringExtra(EXTRA_START_URL);
            if (u != null && (u.startsWith(HOME) || u.startsWith(HOME_LOCK)) && !u.equals(web.getUrl())) web.loadUrl(u);
        }
    }

    private static boolean isIconId(String id) {
        if (id == null) return false;
        for (String x : ICON_IDS) if (x.equals(id)) return true;
        return false;
    }

    private ComponentName iconComponent(String id) {
        return new ComponentName(getPackageName(),
                getPackageName() + ".Icon" + Character.toUpperCase(id.charAt(0)) + id.substring(1));
    }

    private String currentIconId() {
        PackageManager pm = getPackageManager();
        for (String id : ICON_IDS) {
            int st = pm.getComponentEnabledSetting(iconComponent(id));
            if (st == PackageManager.COMPONENT_ENABLED_STATE_ENABLED) return id;
            if (st == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT && "mint".equals(id)) return id;
        }
        SharedPreferences sp = getSharedPreferences(PREFS, MODE_PRIVATE);
        String saved = sp.getString(PREF_ICON, "mint");
        return isIconId(saved) ? saved : "mint";
    }

    private synchronized String applyIcon(String id) {
        if (!isIconId(id)) return "{\"ok\":false,\"error\":\"unknown\"}";
        try {
            PackageManager pm = getPackageManager();
            // enable the new alias first so the launcher never sees zero icons
            pm.setComponentEnabledSetting(iconComponent(id),
                    PackageManager.COMPONENT_ENABLED_STATE_ENABLED, PackageManager.DONT_KILL_APP);
            for (String other : ICON_IDS) {
                if (other.equals(id)) continue;
                ComponentName cn = iconComponent(other);
                if (pm.getComponentEnabledSetting(cn) != PackageManager.COMPONENT_ENABLED_STATE_DISABLED) {
                    pm.setComponentEnabledSetting(cn,
                            PackageManager.COMPONENT_ENABLED_STATE_DISABLED, PackageManager.DONT_KILL_APP);
                }
            }
            getSharedPreferences(PREFS, MODE_PRIVATE).edit().putString(PREF_ICON, id).apply();
            return "{\"ok\":true,\"current\":\"" + id + "\"}";
        } catch (Exception e) {
            return "{\"ok\":false,\"error\":\"apply\"}";
        }
    }

    private static String jsonEsc(String s) {
        StringBuilder b = new StringBuilder(s.length() + 8);
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (c == '\\') b.append("\\\\");
            else if (c == '"') b.append("\\\"");
            else if (c == '\n') b.append("\\n");
            else if (c == '\r') b.append("\\r");
            else if (c == '\t') b.append("\\t");
            else if (c < 0x20) b.append(String.format("\\u%04x", (int) c));
            else b.append(c);
        }
        return b.toString();
    }

    // ---- Material You dynamic colors (Android 12+): the WebView pages follow the system
    // wallpaper palette by overriding the panel's CSS custom properties with system_* tones. ----

    /** Read an Android 12+ Material You system color resource (e.g. system_accent1_400), 0 if absent. */
    private int systemColor(String name) {
        if (Build.VERSION.SDK_INT < 31) return 0;
        try {
            int id = getResources().getIdentifier(name, "color", "android");
            if (id == 0) return 0;
            return getColor(id);
        } catch (Throwable t) {
            return 0;
        }
    }

    /** Material tone (0..100) of a system palette group ("accent1", "neutral2", ...).
     *  Android names the resources in reverse: suffix = (100 - tone) * 10
     *  (system_accent1_0 = tone 100, system_accent1_1000 = tone 0). */
    private int palette(String group, int tone) {
        return systemColor("system_" + group + "_" + ((100 - tone) * 10));
    }

    private static int mixColor(int a, int b, float t) {
        int ar = (a >> 16) & 0xFF, ag = (a >> 8) & 0xFF, ab = a & 0xFF;
        int br = (b >> 16) & 0xFF, bg = (b >> 8) & 0xFF, bb = b & 0xFF;
        int r = Math.round(ar + (br - ar) * t);
        int g = Math.round(ag + (bg - ag) * t);
        int bl = Math.round(ab + (bb - ab) * t);
        return 0xFF000000 | (r << 16) | (g << 8) | bl;
    }

    private static String hex(int c) {
        return String.format("#%06X", c & 0xFFFFFF);
    }

    private static void put(StringBuilder b, String name, int color) {
        b.append("--").append(name).append(':').append(hex(color)).append(';');
    }

    private static boolean hasPalette(int... colors) {
        for (int c : colors) if (c == 0) return false;
        return true;
    }

    /** CSS overriding the panel M3 tokens with the system (wallpaper) palette for the current
     *  light/dark mode; null on Android < 12. Injected directly (no prefers-color-scheme needed). */
    private String buildSystemColorCss() {
        int a1_10 = palette("accent1", 10), a1_20 = palette("accent1", 20), a1_30 = palette("accent1", 30);
        int a1_40 = palette("accent1", 40), a1_80 = palette("accent1", 80), a1_90 = palette("accent1", 90);
        int a1_100 = palette("accent1", 100);
        int a2_10 = palette("accent2", 10), a2_20 = palette("accent2", 20), a2_30 = palette("accent2", 30);
        int a2_40 = palette("accent2", 40), a2_80 = palette("accent2", 80), a2_90 = palette("accent2", 90);
        int a2_100 = palette("accent2", 100);
        int a3_10 = palette("accent3", 10), a3_20 = palette("accent3", 20), a3_30 = palette("accent3", 30);
        int a3_40 = palette("accent3", 40), a3_80 = palette("accent3", 80), a3_90 = palette("accent3", 90);
        int a3_100 = palette("accent3", 100);
        int n1_0 = palette("neutral1", 0), n1_10 = palette("neutral1", 10), n1_20 = palette("neutral1", 20);
        int n1_30 = palette("neutral1", 30), n1_90 = palette("neutral1", 90), n1_100 = palette("neutral1", 100);
        int n2_30 = palette("neutral2", 30), n2_50 = palette("neutral2", 50), n2_60 = palette("neutral2", 60);
        int n2_80 = palette("neutral2", 80);
        if (!hasPalette(a1_10, a1_20, a1_30, a1_40, a1_80, a1_90, a1_100,
                a2_10, a2_20, a2_30, a2_40, a2_80, a2_90, a2_100,
                a3_10, a3_20, a3_30, a3_40, a3_80, a3_90, a3_100,
                n1_0, n1_10, n1_20, n1_30, n1_90, n1_100,
                n2_30, n2_50, n2_60, n2_80)) return null;
        boolean night = (getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK)
                == Configuration.UI_MODE_NIGHT_YES;

        StringBuilder b = new StringBuilder(":root{color-scheme:");
        b.append(night ? "dark;" : "light;");
        if (!night) {
            put(b, "primary", a1_40);
            put(b, "on-primary", a1_100);
            put(b, "primary-container", a1_90);
            put(b, "on-primary-container", a1_10);
            put(b, "secondary", a2_40);
            put(b, "on-secondary", a2_100);
            put(b, "secondary-container", a2_90);
            put(b, "on-secondary-container", a2_10);
            put(b, "tertiary", a3_40);
            put(b, "on-tertiary", a3_100);
            put(b, "tertiary-container", a3_90);
            put(b, "on-tertiary-container", a3_10);
            put(b, "error", 0xFFB3261E);
            put(b, "on-error", 0xFFFFFFFF);
            put(b, "error-container", 0xFFF9DEDC);
            put(b, "on-error-container", 0xFF410E0B);
            put(b, "surface", mixColor(n1_90, n1_100, 0.8f));
            put(b, "on-surface", n1_10);
            put(b, "on-surface-variant", n2_30);
            put(b, "surface-container-lowest", n1_100);
            put(b, "surface-container-low", mixColor(n1_90, n1_100, 0.6f));
            put(b, "surface-container", mixColor(n1_90, n1_100, 0.4f));
            put(b, "surface-container-high", mixColor(n1_90, n1_100, 0.2f));
            put(b, "surface-container-highest", n1_90);
            put(b, "outline", n2_50);
            put(b, "outline-variant", n2_80);
            put(b, "inverse-surface", n1_20);
            put(b, "inverse-on-surface", mixColor(n1_90, n1_100, 0.5f));
            put(b, "ok", 0xFF146C2E);
            put(b, "warn", 0xFF8A5100);
            b.append("--shadow:0 1px 2px rgba(0,0,0,.06),0 2px 8px rgba(0,0,0,.04);");
        } else {
            put(b, "primary", a1_80);
            put(b, "on-primary", a1_20);
            put(b, "primary-container", a1_30);
            put(b, "on-primary-container", a1_90);
            put(b, "secondary", a2_80);
            put(b, "on-secondary", a2_20);
            put(b, "secondary-container", a2_30);
            put(b, "on-secondary-container", a2_90);
            put(b, "tertiary", a3_80);
            put(b, "on-tertiary", a3_20);
            put(b, "tertiary-container", a3_30);
            put(b, "on-tertiary-container", a3_90);
            put(b, "error", 0xFFF2B8B5);
            put(b, "on-error", 0xFF601410);
            put(b, "error-container", 0xFF8C1D18);
            put(b, "on-error-container", 0xFFF9DEDC);
            put(b, "surface", mixColor(n1_0, n1_10, 0.6f));
            put(b, "on-surface", n1_90);
            put(b, "on-surface-variant", n2_80);
            put(b, "surface-container-lowest", mixColor(n1_0, n1_10, 0.4f));
            put(b, "surface-container-low", n1_10);
            put(b, "surface-container", mixColor(n1_10, n1_20, 0.2f));
            put(b, "surface-container-high", mixColor(n1_10, n1_20, 0.7f));
            put(b, "surface-container-highest", mixColor(n1_20, n1_30, 0.2f));
            put(b, "outline", n2_60);
            put(b, "outline-variant", n2_30);
            put(b, "inverse-surface", n1_90);
            put(b, "inverse-on-surface", n1_20);
            put(b, "ok", 0xFF7ADB8F);
            put(b, "warn", 0xFFFFB95C);
            b.append("--shadow:none;");
        }
        b.append('}');
        return b.toString();
    }

    /** Window background color from the system neutral palette (matches the page surface), 0 if unavailable. */
    private int dynamicSurfaceColor() {
        int n1_0 = palette("neutral1", 0), n1_10 = palette("neutral1", 10);
        int n1_90 = palette("neutral1", 90), n1_100 = palette("neutral1", 100);
        if (!hasPalette(n1_0, n1_10, n1_90, n1_100)) return 0;
        boolean night = (getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK)
                == Configuration.UI_MODE_NIGHT_YES;
        return night ? mixColor(n1_0, n1_10, 0.6f) : mixColor(n1_90, n1_100, 0.8f);
    }

    /** Inject / refresh the system-color stylesheet in the current page (no-op before Android 12). */
    private void injectSystemColors() {
        if (web == null) return;
        final String css = buildSystemColorCss();
        if (css == null) return;
        final String js = "(function(){try{var s=document.getElementById('dc-sys-colors');"
                + "if(!s){s=document.createElement('style');s.id='dc-sys-colors';"
                + "(document.head||document.documentElement).appendChild(s);}"
                + "s.textContent=\"" + jsonEsc(css) + "\";}catch(e){}})()";
        web.evaluateJavascript(js, null);
    }

    private final class IconBridge {
        @JavascriptInterface
        public String iconState() {
            return "{\"ok\":true,\"current\":\"" + currentIconId() + "\"}";
        }

        @JavascriptInterface
        public String setIcon(String id) {
            return applyIcon(id);
        }

        /** Installed apps with their display labels (localized by the system), for the Root access card.
         *  Runs on the WebView JavaBridge thread, not the UI thread. */
        @JavascriptInterface
        public String listApps() {
            try {
                PackageManager pm = getPackageManager();
                List<ApplicationInfo> apps = pm.getInstalledApplications(0);
                StringBuilder sb = new StringBuilder(64 * 1024);
                sb.append("{\"ok\":true,\"apps\":[");
                boolean first = true;
                for (int i = 0; i < apps.size(); i++) {
                    ApplicationInfo ai = apps.get(i);
                    String pkg = ai.packageName;
                    if (pkg == null || pkg.isEmpty()) continue;
                    CharSequence cs = pm.getApplicationLabel(ai);
                    String label = (cs == null || cs.length() == 0) ? pkg : cs.toString();
                    int sys = (ai.flags & ApplicationInfo.FLAG_SYSTEM) != 0 ? 1 : 0;
                    if (!first) sb.append(',');
                    first = false;
                    sb.append("{\"pkg\":\"").append(jsonEsc(pkg))
                      .append("\",\"label\":\"").append(jsonEsc(label))
                      .append("\",\"uid\":").append(ai.uid)
                      .append(",\"sys\":").append(sys).append('}');
                }
                sb.append("]}");
                return sb.toString();
            } catch (Throwable t) {
                return "{\"ok\":false,\"error\":\"list\"}";
            }
        }

        /** Open the native change-username/password dialog (panel settings sheet). */
        @JavascriptInterface
        public void openAccount() {
            runOnUiThread(() -> openAccountDialog());
        }

        /** Error page retry: probe 8099 / 8098 again and load whichever is up. */
        @JavascriptInterface
        public void reload() {
            runOnUiThread(() -> loadHome());
        }

        @JavascriptInterface
        public void setBars(final String mode) {
            final String m = ("dark".equals(mode) || "light".equals(mode)) ? mode : "auto";
            getSharedPreferences(PREFS, MODE_PRIVATE).edit().putString("bars", m).apply();
            runOnUiThread(() -> {
                barsOverride = m;
                applySystemBars();
            });
        }
    }

    private boolean canDialog() {
        return !isFinishing() && !isDestroyed();
    }

    /** True when something is listening on 127.0.0.1:port (short timeout, called off the UI thread). */
    private static boolean portUp(int port) {
        Socket s = new Socket();
        try {
            s.connect(new InetSocketAddress("127.0.0.1", port), 400);
            return true;
        } catch (Exception e) {
            return false;
        } finally {
            try { s.close(); } catch (Exception ignored) { }
        }
    }

    /** Load the main panel (8099) if present, otherwise the guard/lock panel (8098). */
    private void loadHome() {
        if (web == null) return;
        new Thread(() -> {
            final String u = portUp(8099) ? HOME : (portUp(8098) ? HOME_LOCK : HOME);
            runOnUiThread(() -> { if (web != null) web.loadUrl(u); });
        }).start();
    }

    /** POST to the lock panel API (8098) with the app key cookie; returns the body or null. */
    private String postLockApi(String body) {
        HttpURLConnection c = null;
        try {
            c = (HttpURLConnection) new URL("http://127.0.0.1:8098/cgi-bin/api.sh").openConnection();
            c.setConnectTimeout(3000);
            c.setReadTimeout(6000);
            c.setRequestMethod("POST");
            c.setDoOutput(true);
            c.setRequestProperty("Content-Type", "application/x-www-form-urlencoded");
            c.setRequestProperty("Cookie", "dc_auth=" + appKey);
            byte[] out = body.getBytes("UTF-8");
            c.setFixedLengthStreamingMode(out.length);
            OutputStream os = c.getOutputStream();
            os.write(out);
            os.close();
            int code = c.getResponseCode();
            InputStream is = (code >= 400) ? c.getErrorStream() : c.getInputStream();
            if (is == null) return null;
            ByteArrayOutputStream bo = new ByteArrayOutputStream();
            byte[] buf = new byte[2048];
            int n;
            while ((n = is.read(buf)) > 0) bo.write(buf, 0, n);
            is.close();
            return bo.toString("UTF-8");
        } catch (Exception e) {
            return null;
        } finally {
            if (c != null) c.disconnect();
        }
    }

    private void toast(final String msg) {
        if (canDialog()) Toast.makeText(this, msg, Toast.LENGTH_SHORT).show();
    }

    /** Native dialog: change the browser login (username / password) of the local panel. */
    private void openAccountDialog() {
        if (!canDialog()) return;
        new Thread(() -> {
            String cur = "";
            String r = postLockApi("action=credstate");
            if (r != null) {
                java.util.regex.Matcher m = java.util.regex.Pattern
                        .compile("\"user\"\\s*:\\s*\"([^\"]*)\"").matcher(r);
                if (m.find()) cur = m.group(1);
            }
            final String user0 = cur;
            runOnUiThread(() -> { if (canDialog()) showAccountDialog(user0); });
        }).start();
    }

    private void showAccountDialog(String currentUser) {
        final EditText eUser = new EditText(this);
        eUser.setInputType(InputType.TYPE_CLASS_TEXT);
        eUser.setHint("Username");
        eUser.setText(currentUser == null ? "" : currentUser);
        eUser.setSingleLine(true);
        final EditText ePass = new EditText(this);
        ePass.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PASSWORD);
        ePass.setHint("New password (at least 4 characters)");
        ePass.setSingleLine(true);
        final EditText ePass2 = new EditText(this);
        ePass2.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PASSWORD);
        ePass2.setHint("Repeat new password");
        ePass2.setSingleLine(true);
        LinearLayout ll = new LinearLayout(this);
        ll.setOrientation(LinearLayout.VERTICAL);
        int pad = Math.round(20 * getResources().getDisplayMetrics().density);
        ll.setPadding(pad, pad / 2, pad, 0);
        ll.addView(eUser);
        ll.addView(ePass);
        ll.addView(ePass2);
        new AlertDialog.Builder(this)
                .setTitle("Change panel sign-in")
                .setMessage("Username and password used when opening http://127.0.0.1:8098/ in a browser.\n"
                        + "The app itself needs no sign-in; after saving, browsers must sign in again with the new credentials.")
                .setView(ll)
                .setPositiveButton("Save", (d, w) -> {
                    String u = eUser.getText().toString().trim();
                    String p = ePass.getText().toString();
                    String p2 = ePass2.getText().toString();
                    if (u.isEmpty()) { toast("Username cannot be empty"); return; }
                    if (p.length() < 4) { toast("Password must be at least 4 characters"); return; }
                    if (!p.equals(p2)) { toast("Passwords do not match"); return; }
                    saveCreds(u, p);
                })
                .setNegativeButton(android.R.string.cancel, null)
                .show();
    }

    private void saveCreds(final String user, final String pass) {
        new Thread(() -> {
            String body;
            try {
                body = "action=setcred&user=" + URLEncoder.encode(user, "UTF-8")
                        + "&pass=" + URLEncoder.encode(pass, "UTF-8");
            } catch (Exception e) {
                body = "action=setcred&user=" + user + "&pass=" + pass;
            }
            String r = postLockApi(body);
            final String msg;
            if (r == null) msg = "Save failed: panel not responding";
            else if (r.contains("\"ok\":true")) msg = "Saved — browsers must sign in again with the new credentials";
            else if (r.contains("\"error\":\"baduser\"")) msg = "Username may only contain letters, digits and . _ -";
            else if (r.contains("\"error\":\"shortpass\"")) msg = "Password must be at least 4 characters";
            else if (r.contains("\"error\":\"auth\"")) msg = "App failed panel authentication (appkey mismatch?)";
            else msg = "Save failed";
            runOnUiThread(() -> toast(msg));
        }).start();
    }

    private boolean handleUrl(Uri uri) {
        if (uri == null) return false;
        String scheme = uri.getScheme();
        String host = uri.getHost();
        // every local page (8099 main panel, 8098 lock guard, 9090 monitor) stays inside the app
        if (("http".equalsIgnoreCase(scheme) || "https".equalsIgnoreCase(scheme))
                && (HOST.equals(host) || "localhost".equalsIgnoreCase(host))) {
            return false;
        }
        openExternal(uri);
        return true;
    }

    private void openExternal(Uri uri) {
        try {
            Intent i = new Intent(Intent.ACTION_VIEW, uri);
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            startActivity(i);
        } catch (ActivityNotFoundException e) {
            Toast.makeText(this, "No app to open this link", Toast.LENGTH_SHORT).show();
        }
    }

    private void showErrorPage() {
        if (web == null) return;
        web.loadDataWithBaseURL(HOME, ERR_HTML, "text/html", "utf-8", null);
    }

    @Override
    protected void onSaveInstanceState(Bundle outState) {
        super.onSaveInstanceState(outState);
        if (web != null) web.saveState(outState);
    }

    @Override
    protected void onResume() {
        super.onResume();
        if (web != null) web.onResume();
    }

    @Override
    protected void onPause() {
        if (web != null) web.onPause();
        super.onPause();
    }

    @Override
    protected void onDestroy() {
        if (web != null) {
            web.destroy();
            web = null;
        }
        super.onDestroy();
    }

    @Override
    public void onBackPressed() {
        if (web == null) {
            super.onBackPressed();
            return;
        }
        // let the page close its own overlays first (settings sheet, app picker, search results)
        web.evaluateJavascript(
                "(function(){try{return !!(window.__bmBack&&window.__bmBack());}catch(e){return false;}})()",
                new ValueCallback<String>() {
                    @Override
                    public void onReceiveValue(String v) {
                        if ("true".equals(v)) return;
                        if (web != null && web.canGoBack()) web.goBack();
                        else MainActivity.super.onBackPressed();
                    }
                });
    }
}
