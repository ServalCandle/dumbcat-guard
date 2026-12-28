package com.servalcandle.xsim;

import android.telephony.TelephonyManager;

import java.util.concurrent.atomic.AtomicBoolean;

import de.robv.android.xposed.IXposedHookLoadPackage;
import de.robv.android.xposed.XC_MethodHook;
import de.robv.android.xposed.XC_MethodReplacement;
import de.robv.android.xposed.XposedBridge;
import de.robv.android.xposed.XposedHelpers;
import de.robv.android.xposed.callbacks.XC_LoadPackage.LoadPackageParam;

/**
 * Minimal per-app SIM spoof: only affects com.twitter.android (X).
 * Makes TelephonyManager report Singtel / Singapore instead of the real SIM.
 */
public class MainHook implements IXposedHookLoadPackage {

    private static final String TAG = "XSimSpoof: ";
    private static final String TARGET_PKG = "com.twitter.android";

    private static final String OPERATOR_NUMERIC = "52501"; // MCC 525 (Singapore) + MNC 01 (Singtel)
    private static final String OPERATOR_NAME = "Singtel";
    private static final String COUNTRY_ISO = "sg";

    private static void replace(final Class<?> cls, final String method, final Object value) {
        try {
            final AtomicBoolean logged = new AtomicBoolean(false);
            XposedHelpers.findAndHookMethod(cls, method, new XC_MethodReplacement() {
                @Override
                protected Object replaceHookedMethod(XC_MethodHook.MethodHookParam param) {
                    if (logged.compareAndSet(false, true)) {
                        XposedBridge.log(TAG + method + "() -> " + value);
                    }
                    return value;
                }
            });
        } catch (Throwable t) {
            XposedBridge.log(TAG + "failed to hook " + method + ": " + t);
        }
    }

    @Override
    public void handleLoadPackage(LoadPackageParam lpparam) {
        if (!TARGET_PKG.equals(lpparam.packageName)) return;

        XposedBridge.log(TAG + "hooking " + lpparam.packageName + " (" + lpparam.processName + ")");
        try {
            Class<?> tm = XposedHelpers.findClass("android.telephony.TelephonyManager", lpparam.classLoader);
            replace(tm, "getSimOperator", OPERATOR_NUMERIC);
            replace(tm, "getSimOperatorName", OPERATOR_NAME);
            replace(tm, "getSimCountryIso", COUNTRY_ISO);
            replace(tm, "getNetworkOperator", OPERATOR_NUMERIC);
            replace(tm, "getNetworkOperatorName", OPERATOR_NAME);
            replace(tm, "getNetworkCountryIso", COUNTRY_ISO);
            replace(tm, "getSimState", TelephonyManager.SIM_STATE_READY);
            replace(tm, "getPhoneType", TelephonyManager.PHONE_TYPE_GSM);
        } catch (Throwable t) {
            XposedBridge.log(TAG + "init failed: " + t);
        }
    }
}
