package com.screenmind.focuscloak;

import android.app.Activity;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.PixelCopy;
import android.view.View;
import android.view.Window;
import android.view.WindowManager;

import de.robv.android.xposed.IXposedHookLoadPackage;
import de.robv.android.xposed.XC_MethodHook;
import de.robv.android.xposed.XposedBridge;
import de.robv.android.xposed.XposedHelpers;
import de.robv.android.xposed.callbacks.XC_LoadPackage;

public class FocusCloak implements IXposedHookLoadPackage {
    private static final String TAG = "FocusCloak";
    private static volatile byte[] lastExamkeeperImage;
    private static final Object SEED_LOCK = new Object();
    private static volatile Bitmap seedBitmap;
    private static volatile Activity seedActivity;
    private static volatile boolean projectionActive;
    private static volatile boolean seedLogged;
    private static Handler seedHandler;
    private static final long SEED_INTERVAL_MS = 8000;
    private static final Runnable SEED_RUNNABLE = new Runnable() {
        @Override
        public void run() {
            captureSeed();
        }
    };

    @Override
    public void handleLoadPackage(XC_LoadPackage.LoadPackageParam lpparam) throws Throwable {
        String pkg = lpparam.packageName;
        if (pkg == null || lpparam.processName == null) return;
        if (!pkg.equals(lpparam.processName)) return;
        if (pkg.equals("com.android.systemui")) {
            XposedBridge.log(TAG + ": [MP] loading SystemUI hooks");
            hookSystemUi(lpparam);
            return;
        }
        if (!pkg.equals("com.example.mockexam") && !pkg.equals("com.chaoxing.mobile") && !pkg.equals("com.cxrootkit.examcheck")) return;

        XposedBridge.log(TAG + ": loading hooks for " + pkg);
        hookFocus(pkg, lpparam);
        hookTopResumed(pkg, lpparam);
        hookStop(pkg, lpparam);
        hookOverlayHide(pkg, lpparam);
        hookFlagSecure(pkg, lpparam);
        hookIme(pkg, lpparam);
        probeMonitor(pkg, lpparam);
        probeHttp(pkg, lpparam);
        hookSeedCapture(pkg, lpparam);
        hookDexDump(pkg, lpparam);
    }

    /**
     * Dump decrypted dex buffers that the packer (SecNeo) loads at runtime.
     */
    private void hookDexDump(final String pkg, XC_LoadPackage.LoadPackageParam lpparam) {
        if (!pkg.equals("com.chaoxing.mobile")) return;
        try {
            Class<?> inMem = XposedHelpers.findClassIfExists("dalvik.system.InMemoryDexClassLoader", lpparam.classLoader);
            if (inMem != null) {
                XposedBridge.hookAllConstructors(inMem, new XC_MethodHook() {
                    @Override
                    protected void beforeHookedMethod(MethodHookParam param) {
                        for (Object a : param.args) {
                            if (a instanceof java.nio.ByteBuffer) {
                                dumpBuffer((java.nio.ByteBuffer) a, "inmem");
                            } else if (a instanceof java.nio.ByteBuffer[]) {
                                for (java.nio.ByteBuffer b : (java.nio.ByteBuffer[]) a) {
                                    dumpBuffer(b, "inmem");
                                }
                            }
                        }
                    }
                });
                XposedBridge.log(TAG + ": [DEX] inmem hook installed");
            } else {
                XposedBridge.log(TAG + ": [DEX] InMemoryDexClassLoader missing");
            }
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": [DEX] inmem hook FAILED: " + t);
        }
        try {
            Class<?> dcl = XposedHelpers.findClassIfExists("dalvik.system.DexClassLoader", lpparam.classLoader);
            if (dcl != null) {
                XposedBridge.hookAllConstructors(dcl, new XC_MethodHook() {
                    @Override
                    protected void beforeHookedMethod(MethodHookParam param) {
                        for (Object a : param.args) {
                            if (a instanceof String) {
                                copyDexFile((String) a, "dexcl");
                            }
                        }
                    }
                });
                XposedBridge.log(TAG + ": [DEX] DexClassLoader hook installed");
            }
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": [DEX] DexClassLoader hook FAILED: " + t);
        }
        try {
            Class<?> pcl = XposedHelpers.findClassIfExists("dalvik.system.PathClassLoader", lpparam.classLoader);
            if (pcl != null) {
                XposedBridge.hookAllConstructors(pcl, new XC_MethodHook() {
                    @Override
                    protected void beforeHookedMethod(MethodHookParam param) {
                        for (Object a : param.args) {
                            if (a instanceof String) {
                                copyDexFile((String) a, "pcl");
                            }
                        }
                    }
                });
                XposedBridge.log(TAG + ": [DEX] PathClassLoader hook installed");
            }
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": [DEX] PathClassLoader hook FAILED: " + t);
        }
        try {
            Class<?> dexFile = XposedHelpers.findClassIfExists("dalvik.system.DexFile", lpparam.classLoader);
            if (dexFile != null) {
                XposedBridge.hookAllMethods(dexFile, "loadDex", new XC_MethodHook() {
                    @Override
                    protected void beforeHookedMethod(MethodHookParam param) {
                        if (param.args.length > 0 && param.args[0] instanceof String) {
                            copyDexFile((String) param.args[0], "dexfile");
                        }
                    }
                });
                XposedBridge.log(TAG + ": [DEX] DexFile.loadDex hook installed");
            }
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": [DEX] DexFile hook FAILED: " + t);
        }
    }

    private static final java.util.concurrent.atomic.AtomicInteger DEX_SEQ =
            new java.util.concurrent.atomic.AtomicInteger(0);

    private static void dumpBuffer(java.nio.ByteBuffer buf, String tag) {
        try {
            if (buf == null) return;
            java.nio.ByteBuffer dup = buf.duplicate();
            int len = dup.remaining();
            if (len < 64) return;
            byte[] data = new byte[len];
            dup.get(data);
            if (!(data[0] == 'd' && data[1] == 'e' && data[2] == 'x' && data[3] == '\n')) {
                XposedBridge.log(TAG + ": [DEX] " + tag + " buffer " + len + " no dex magic");
                return;
            }
            java.io.File dir = new java.io.File("/data/data/com.chaoxing.mobile/files/dexdump");
            dir.mkdirs();
            java.io.File f = new java.io.File(dir, tag + "_" + System.currentTimeMillis()
                    + "_" + DEX_SEQ.incrementAndGet() + ".dex");
            java.io.FileOutputStream fos = new java.io.FileOutputStream(f);
            fos.write(data);
            fos.close();
            XposedBridge.log(TAG + ": [DEX] saved " + f.getAbsolutePath() + " bytes=" + len);
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": [DEX] dumpBuffer failed: " + t);
        }
    }

    private static void copyDexFile(String path, String tag) {
        try {
            if (path == null) return;
            java.io.File src = new java.io.File(path);
            if (!src.exists() || !src.isFile() || src.length() < 64) return;
            java.io.FileInputStream fis = new java.io.FileInputStream(src);
            byte[] head = new byte[4];
            int n = fis.read(head);
            if (n < 4 || !(head[0] == 'd' && head[1] == 'e' && head[2] == 'x' && head[3] == '\n')) {
                fis.close();
                return;
            }
            java.io.File dir = new java.io.File("/data/data/com.chaoxing.mobile/files/dexdump");
            dir.mkdirs();
            java.io.File f = new java.io.File(dir, tag + "_" + System.currentTimeMillis()
                    + "_" + DEX_SEQ.incrementAndGet() + "_" + src.getName());
            java.io.FileOutputStream fos = new java.io.FileOutputStream(f);
            byte[] buf = new byte[65536];
            int r;
            while ((r = fis.read(buf)) > 0) {
                fos.write(buf, 0, r);
            }
            fis.close();
            fos.close();
            XposedBridge.log(TAG + ": [DEX] copied " + path + " -> " + f.getAbsolutePath()
                    + " bytes=" + f.length());
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": [DEX] copyDexFile failed: " + t);
        }
    }

    /**
     * Diagnostic only: Chaoxing's own "用户行为" uploader logs through the
     * ChaoxingMonitor tag without any UI. Log the stack so we can find the
     * method that builds the uploaded payload, and dump the monitor beans.
     */
    private void probeMonitor(final String pkg, XC_LoadPackage.LoadPackageParam lpparam) {
        if (!pkg.equals("com.chaoxing.mobile")) return;
        try {
            XposedHelpers.findAndHookMethod("android.util.Log", lpparam.classLoader,
                    "i", String.class, String.class, new XC_MethodHook() {
                        @Override
                        protected void beforeHookedMethod(MethodHookParam param) {
                            String tag = (String) param.args[0];
                            if ("ChaoxingMonitor".equals(tag)) {
                                XposedBridge.log(TAG + ": [MON-LOG] " + param.args[1]);
                                StackTraceElement[] st = new Throwable().getStackTrace();
                                StringBuilder sb = new StringBuilder();
                                for (int i = 0; i < st.length && i < 40; i++) {
                                    sb.append(st[i].getClassName()).append('#')
                                            .append(st[i].getMethodName()).append(':')
                                            .append(st[i].getLineNumber()).append(" | ");
                                }
                                XposedBridge.log(TAG + ": [MON-STACK] " + sb);
                            }
                        }
                    });
            XposedBridge.log(TAG + ": monitor log probe installed");
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": monitor log probe FAILED: " + t);
        }

        try {
            Class<?> gson = XposedHelpers.findClassIfExists("com.google.gson.Gson", lpparam.classLoader);
            if (gson != null) {
                XposedBridge.hookAllMethods(gson, "toJson", new XC_MethodHook() {
                    @Override
                    protected void afterHookedMethod(MethodHookParam param) {
                        try {
                            Object res = param.getResult();
                            if (!(res instanceof String) || param.args.length == 0) return;
                            Object o = param.args[0];
                            if (o == null) return;
                            String cn = o.getClass().getName();
                            if (cn.contains("monitor") || cn.contains("UserEvent")
                                    || cn.contains("MonitorUserEventData")) {
                                String s = (String) res;
                                XposedBridge.log(TAG + ": [MON-JSON] " + cn + " :: "
                                        + (s.length() > 4000 ? s.substring(0, 4000) : s));
                            }
                        } catch (Throwable ignored) {
                        }
                    }
                });
                XposedBridge.log(TAG + ": monitor gson probe installed");
            } else {
                XposedBridge.log(TAG + ": monitor gson probe skipped (no Gson)");
            }
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": monitor gson probe FAILED: " + t);
        }

        String[] names = {
                "com.chaoxing.monitor.service.MonitorService",
                "com.chaoxing.monitor.bean.UserEvent",
                "com.chaoxing.monitor.bean.UserEventExt",
                "com.chaoxing.monitor.bean.MonitorUserEventData",
                "com.chaoxing.monitor.bean.DeviceInfo",
                "com.chaoxing.monitor.bean.APPInfo",
                "com.chaoxing.monitor.bean.UserInfo",
                "com.chaoxing.mobile.exam.upload.ScreenMonitorUploadDispatcher"
        };
        for (String n : names) {
            try {
                Class<?> c = XposedHelpers.findClassIfExists(n, lpparam.classLoader);
                if (c == null) {
                    XposedBridge.log(TAG + ": [MON-CLS] missing " + n);
                    continue;
                }
                StringBuilder sb = new StringBuilder();
                for (java.lang.reflect.Field f : c.getDeclaredFields()) {
                    if (!java.lang.reflect.Modifier.isStatic(f.getModifiers())) {
                        sb.append(f.getType().getSimpleName()).append(' ').append(f.getName()).append("; ");
                    }
                }
                XposedBridge.log(TAG + ": [MON-FIELDS] " + n + " :: " + sb);
                sb = new StringBuilder();
                for (java.lang.reflect.Method m : c.getDeclaredMethods()) {
                    sb.append(m.getName()).append('/').append(m.getParameterCount()).append("; ");
                }
                XposedBridge.log(TAG + ": [MON-METHODS] " + n + " :: " + sb);
            } catch (Throwable t) {
                XposedBridge.log(TAG + ": [MON-CLS] err " + n + " " + t);
            }
        }
    }

    /**
     * Diagnostic only: log OkHttp request URLs and bodies so the Chaoxing
     * "用户行为" upload payload can be inspected.
     */
    private void probeHttp(final String pkg, XC_LoadPackage.LoadPackageParam lpparam) {
        if (!pkg.equals("com.chaoxing.mobile")) return;
        try {
            Class<?> client = XposedHelpers.findClassIfExists("okhttp3.OkHttpClient", lpparam.classLoader);
            if (client == null) {
                XposedBridge.log(TAG + ": http probe skipped (no OkHttpClient)");
                return;
            }
            XposedBridge.hookAllMethods(client, "newCall", new XC_MethodHook() {
                @Override
                protected void beforeHookedMethod(MethodHookParam param) {
                    try {
                        if (param.args.length != 1 || param.args[0] == null) return;
                        Object req = param.args[0];
                        Object url = XposedHelpers.callMethod(req, "url");
                        String u = String.valueOf(url);
                        if (u.contains("examkeeper")) {
                            Object replaced = replaceExamkeeperRequest(req, lpparam.classLoader);
                            if (replaced != null) {
                                param.args[0] = replaced;
                                req = replaced;
                            }
                        }
                        XposedBridge.log(TAG + ": [HTTP] " + u);
                        try {
                            Object h = XposedHelpers.callMethod(req, "headers");
                            XposedBridge.log(TAG + ": [HTTP-HDR] " + u + " :: " + h);
                        } catch (Throwable ignored) {
                        }
                        Object body;
                        try {
                            body = XposedHelpers.callMethod(req, "body");
                        } catch (Throwable t) {
                            XposedBridge.log(TAG + ": [HTTP-ERR] body() " + t);
                            return;
                        }
                        if (body == null) return;
                        try {
                            String fields = bodyFields(body);
                            if (fields.length() > 0) {
                                XposedBridge.log(TAG + ": [HTTP-BODYFIELDS] " + u + " :: "
                                        + (fields.length() > 2500 ? fields.substring(0, 2500) : fields));
                            }
                            String s = readRequestBody(body, lpparam.classLoader);
                            if (s != null && s.length() > 0) {
                                XposedBridge.log(TAG + ": [HTTP-BODY] " + u + " :: "
                                        + (s.length() > 3000 ? s.substring(0, 3000) : s));
                            }
                        } catch (Throwable t) {
                            XposedBridge.log(TAG + ": [HTTP-ERR] body read: " + t);
                        }
                    } catch (Throwable t) {
                        XposedBridge.log(TAG + ": [HTTP-ERR] " + t);
                    }
                }
            });
            XposedBridge.log(TAG + ": http probe installed");
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": http probe FAILED: " + t);
        }
        try {
            Class<?> bridge = XposedHelpers.findClassIfExists("okhttp3.internal.http.BridgeInterceptor", lpparam.classLoader);
            if (bridge != null) {
                XposedBridge.hookAllMethods(bridge, "intercept", new XC_MethodHook() {
                    @Override
                    protected void beforeHookedMethod(MethodHookParam param) {
                        try {
                            Object chain = param.args[0];
                            Object req = XposedHelpers.callMethod(chain, "request");
                            Object url = XposedHelpers.callMethod(req, "url");
                            String u = String.valueOf(url);
                            Object method = XposedHelpers.callMethod(req, "method");
                            Object h = XposedHelpers.callMethod(req, "headers");
                            XposedBridge.log(TAG + ": [HTTP-FINAL] " + method + " " + u + " :: " + h);
                            Object body = XposedHelpers.callMethod(req, "body");
                            if (body != null) {
                                String s = readRequestBody(body, lpparam.classLoader);
                                if (s != null) {
                                    XposedBridge.log(TAG + ": [HTTP-FINAL-BODY] " + u + " :: "
                                            + (s.length() > 3000 ? s.substring(0, 3000) : s));
                                }
                            }
                        } catch (Throwable ignored) {
                        }
                    }
                });
                XposedBridge.log(TAG + ": bridge probe installed");
            } else {
                XposedBridge.log(TAG + ": bridge probe skipped");
            }
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": bridge probe FAILED: " + t);
        }
    }

    /**
     * Read a RequestBody without okio.Buffer (okio classes are obfuscated in
     * Chaoxing's APK): proxy the BufferedSink interface passed to writeTo().
     */
    private static String readRequestBody(Object body, final ClassLoader cl) {
        byte[] bytes = readRequestBodyBytes(body, cl);
        if (bytes == null) return null;
        try {
            return new String(bytes, "UTF-8");
        } catch (Throwable t) {
            return null;
        }
    }

    private static byte[] readRequestBodyBytes(Object body, final ClassLoader cl) {
        try {
            java.lang.reflect.Method writeTo = null;
            for (java.lang.reflect.Method m : body.getClass().getMethods()) {
                if (m.getName().equals("writeTo") && m.getParameterTypes().length == 1) {
                    writeTo = m;
                    break;
                }
            }
            if (writeTo == null) return null;
            final Class<?> sinkType = writeTo.getParameterTypes()[0];
            if (!sinkType.isInterface()) return null;
            final java.io.ByteArrayOutputStream out = new java.io.ByteArrayOutputStream();
            Object proxy = java.lang.reflect.Proxy.newProxyInstance(cl, new Class<?>[]{sinkType},
                    new java.lang.reflect.InvocationHandler() {
                        @Override
                        public Object invoke(Object p, java.lang.reflect.Method m, Object[] a) {
                            try {
                                String n = m.getName();
                                if (n.equals("write") && a != null && a.length == 2) {
                                    try {
                                        java.lang.reflect.Method ra = a[0].getClass().getMethod("readByteArray");
                                        byte[] bs = (byte[]) ra.invoke(a[0]);
                                        if (bs != null) out.write(bs);
                                    } catch (Throwable ignored) {
                                    }
                                } else if (n.equals("write") && a != null && a.length == 1 && a[0] instanceof byte[]) {
                                    out.write((byte[]) a[0]);
                                } else if (n.equals("write") && a != null && a.length == 3 && a[0] instanceof byte[]) {
                                    out.write((byte[]) a[0], ((Number) a[1]).intValue(), ((Number) a[2]).intValue());
                                } else if ((n.equals("writeUtf8") || n.equals("writeString"))
                                        && a != null && a.length > 0 && a[0] instanceof String) {
                                    out.write(((String) a[0]).getBytes("UTF-8"));
                                } else if (n.equals("writeByte") && a != null && a.length == 1) {
                                    out.write(((Number) a[0]).intValue());
                                }
                            } catch (Throwable ignored) {
                            }
                            return defaultReturn(p, m);
                        }
                    });
            writeTo.invoke(body, proxy);
            return out.toByteArray();
        } catch (Throwable t) {
            return null;
        }
    }

    private static Object defaultReturn(Object proxy, java.lang.reflect.Method m) {
        Class<?> rt = m.getReturnType();
        if (rt == void.class) return null;
        if (!rt.isPrimitive()) {
            return rt.isInstance(proxy) ? proxy : null;
        }
        if (rt == boolean.class) return false;
        if (rt == int.class) return 0;
        if (rt == long.class) return 0L;
        if (rt == short.class) return (short) 0;
        if (rt == byte.class) return (byte) 0;
        if (rt == char.class) return (char) 0;
        if (rt == float.class) return 0f;
        if (rt == double.class) return 0d;
        return null;
    }

    /**
     * Replace a black examkeeper frame with the last non-black examkeeper frame.
     * The task-only MediaProjection session produces pure black once the exam
     * task is no longer visible (backgrounded); the examkeeper upload is the
     * point where that frame leaves the device.
     */
    private static Object replaceExamkeeperRequest(Object req, ClassLoader cl) {
        try {
            Object body = XposedHelpers.callMethod(req, "body");
            if (body == null) return null;
            Class<?> multipart = XposedHelpers.findClassIfExists("okhttp3.MultipartBody", cl);
            if (multipart == null || !multipart.isInstance(body)) return null;
            byte[] image = findImagePart(body, cl);
            if (image == null) return null;
            if (!isBlackImage(image)) {
                lastExamkeeperImage = image;
                return null;
            }
            byte[] seed = seedPng();
            byte[] cached = seed != null ? seed : lastExamkeeperImage;
            if (cached == null) {
                XposedBridge.log(TAG + ": [MP] examkeeper frame black, no seed or cached frame yet");
                return null;
            }
            byte[] whole = readRequestBodyBytes(body, cl);
            if (whole == null) return null;
            byte[] replaced = replaceOnce(whole, image, cached);
            if (replaced == null) {
                XposedBridge.log(TAG + ": [MP] examkeeper frame black, image bytes not found in body");
                return null;
            }
            Object mediaType = XposedHelpers.callMethod(body, "contentType");
            Object newBody = createRequestBody(mediaType, replaced, cl);
            if (newBody == null) return null;
            Object newReq = buildRequestWithBody(req, newBody, cl);
            if (newReq == null) return null;
            XposedBridge.log(TAG + ": [MP] examkeeper black frame replaced by "
                    + (seed != null ? "seed" : "last") + " " + image.length + " -> " + cached.length);
            return newReq;
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": [MP] examkeeper replace failed: " + t);
            return null;
        }
    }

    private static byte[] findImagePart(Object multipartBody, ClassLoader cl) {
        try {
            Object parts = XposedHelpers.callMethod(multipartBody, "parts");
            if (!(parts instanceof java.util.List)) return null;
            for (Object part : (java.util.List<?>) parts) {
                Object partBody = XposedHelpers.callMethod(part, "body");
                if (partBody == null) continue;
                String ct = "";
                try {
                    Object mt = XposedHelpers.callMethod(partBody, "contentType");
                    if (mt != null) ct = mt.toString();
                } catch (Throwable ignored) {
                }
                byte[] b = readRequestBodyBytes(partBody, cl);
                if (b == null || b.length < 8) continue;
                boolean png = (b[0] & 0xff) == 0x89 && b[1] == 0x50 && b[2] == 0x4e && b[3] == 0x47;
                boolean jpg = (b[0] & 0xff) == 0xff && (b[1] & 0xff) == 0xd8;
                if (png || jpg || ct.startsWith("image/")) return b;
            }
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": [MP] find image part failed: " + t);
        }
        return null;
    }

    private static boolean isBlackImage(byte[] data) {
        try {
            BitmapFactory.Options o = new BitmapFactory.Options();
            o.inSampleSize = 8;
            o.inPreferredConfig = Bitmap.Config.RGB_565;
            Bitmap bm = BitmapFactory.decodeByteArray(data, 0, data.length, o);
            if (bm == null) return false;
            int w = bm.getWidth();
            int h = bm.getHeight();
            if (w <= 0 || h <= 0) {
                bm.recycle();
                return false;
            }
            int stepX = Math.max(1, w / 64);
            int stepY = Math.max(1, h / 64);
            int bright = 0;
            int total = 0;
            for (int y = 0; y < h; y += stepY) {
                for (int x = 0; x < w; x += stepX) {
                    int c = bm.getPixel(x, y);
                    int r = (c >> 16) & 0xff;
                    int g = (c >> 8) & 0xff;
                    int b = c & 0xff;
                    int lum = (r * 30 + g * 59 + b * 11) / 100;
                    if (lum > 40) bright++;
                    total++;
                }
            }
            bm.recycle();
            boolean black = total > 0 && ((double) bright / total) < 0.005;
            XposedBridge.log(TAG + ": [MP] examkeeper frame bright=" + bright + "/" + total + " black=" + black);
            return black;
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": [MP] black check failed: " + t);
            return false;
        }
    }

    /**
     * A seed is a recent screenshot of Chaoxing's own window taken while the
     * exam is in the foreground. It fills the gap before the first normal
     * examkeeper upload arrives, and is fresher than the last uploaded frame.
     */
    private static byte[] seedPng() {
        Bitmap copy;
        synchronized (SEED_LOCK) {
            if (seedBitmap == null) return null;
            try {
                copy = seedBitmap.copy(Bitmap.Config.ARGB_8888, false);
            } catch (Throwable t) {
                return null;
            }
        }
        if (copy == null) return null;
        try {
            java.io.ByteArrayOutputStream out = new java.io.ByteArrayOutputStream();
            if (!copy.compress(Bitmap.CompressFormat.PNG, 100, out)) return null;
            return out.toByteArray();
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": [SEED] compress failed: " + t);
            return null;
        } finally {
            copy.recycle();
        }
    }

    private static void clearSeed() {
        synchronized (SEED_LOCK) {
            if (seedBitmap != null) {
                seedBitmap.recycle();
                seedBitmap = null;
            }
        }
        seedLogged = false;
    }

    private static boolean isMostlyBlackBitmap(Bitmap bm) {
        try {
            int w = bm.getWidth();
            int h = bm.getHeight();
            if (w <= 0 || h <= 0) return true;
            int stepX = Math.max(1, w / 64);
            int stepY = Math.max(1, h / 64);
            int bright = 0;
            int total = 0;
            for (int y = 0; y < h; y += stepY) {
                for (int x = 0; x < w; x += stepX) {
                    int c = bm.getPixel(x, y);
                    int r = (c >> 16) & 0xff;
                    int g = (c >> 8) & 0xff;
                    int b = c & 0xff;
                    if ((r * 30 + g * 59 + b * 11) / 100 > 40) bright++;
                    total++;
                }
            }
            return total > 0 && ((double) bright / total) < 0.001;
        } catch (Throwable t) {
            return false;
        }
    }

    private static void scheduleSeed(long delay) {
        if (!projectionActive || seedActivity == null) return;
        if (seedHandler == null) seedHandler = new Handler(Looper.getMainLooper());
        seedHandler.removeCallbacks(SEED_RUNNABLE);
        seedHandler.postDelayed(SEED_RUNNABLE, delay);
    }

    private static void stopSeedLoop() {
        if (seedHandler != null) seedHandler.removeCallbacks(SEED_RUNNABLE);
    }

    private static void captureSeed() {
        try {
            if (!projectionActive) return;
            Activity a = seedActivity;
            if (a == null || a.isFinishing()) return;
            Window w = a.getWindow();
            if (w == null) return;
            View decor = w.getDecorView();
            int cw = decor.getWidth();
            int ch = decor.getHeight();
            if (cw <= 0 || ch <= 0) {
                scheduleSeed(700);
                return;
            }
            final Bitmap bmp;
            try {
                bmp = Bitmap.createBitmap(cw, ch, Bitmap.Config.ARGB_8888);
            } catch (Throwable t) {
                scheduleSeed(SEED_INTERVAL_MS);
                return;
            }
            try {
                PixelCopy.request(w, bmp, new PixelCopy.OnPixelCopyFinishedListener() {
                    @Override
                    public void onPixelCopyFinished(int result) {
                        if (result == PixelCopy.SUCCESS && !isMostlyBlackBitmap(bmp)) {
                            synchronized (SEED_LOCK) {
                                Bitmap old = seedBitmap;
                                seedBitmap = bmp;
                                if (old != null && old != bmp) old.recycle();
                            }
                            if (!seedLogged) {
                                seedLogged = true;
                                XposedBridge.log(TAG + ": [SEED] captured " + bmp.getWidth() + "x" + bmp.getHeight());
                            }
                        } else {
                            bmp.recycle();
                        }
                    }
                }, seedHandler);
            } catch (Throwable t) {
                bmp.recycle();
                XposedBridge.log(TAG + ": [SEED] capture failed: " + t);
            }
            scheduleSeed(SEED_INTERVAL_MS);
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": [SEED] capture loop failed: " + t);
            scheduleSeed(SEED_INTERVAL_MS);
        }
    }

    private static byte[] replaceOnce(byte[] whole, byte[] oldPart, byte[] newPart) {
        if (whole == null || oldPart == null || oldPart.length == 0 || newPart == null) return null;
        int idx = findBytes(whole, oldPart);
        if (idx < 0) return null;
        byte[] out = new byte[whole.length - oldPart.length + newPart.length];
        System.arraycopy(whole, 0, out, 0, idx);
        System.arraycopy(newPart, 0, out, idx, newPart.length);
        System.arraycopy(whole, idx + oldPart.length, out, idx + newPart.length,
                whole.length - idx - oldPart.length);
        return out;
    }

    private static int findBytes(byte[] data, byte[] pat) {
        if (data == null || pat == null || pat.length == 0 || data.length < pat.length) return -1;
        int limit = data.length - pat.length;
        for (int i = 0; i <= limit; i++) {
            if (data[i] != pat[0]) continue;
            boolean ok = true;
            for (int j = 1; j < pat.length; j++) {
                if (data[i + j] != pat[j]) {
                    ok = false;
                    break;
                }
            }
            if (ok) return i;
        }
        return -1;
    }

    private static Object createRequestBody(Object mediaType, byte[] bytes, ClassLoader cl) {
        try {
            Class<?> rb = XposedHelpers.findClassIfExists("okhttp3.RequestBody", cl);
            Class<?> mt = XposedHelpers.findClassIfExists("okhttp3.MediaType", cl);
            if (rb == null || mt == null) return null;
            for (java.lang.reflect.Method m : rb.getMethods()) {
                if (!m.getName().equals("create") || m.getParameterTypes().length != 2) continue;
                Class<?> p0 = m.getParameterTypes()[0];
                Class<?> p1 = m.getParameterTypes()[1];
                if (p0 == mt && p1 == byte[].class) {
                    return m.invoke(null, mediaType, bytes);
                }
                if (p0 == byte[].class && p1 == mt) {
                    return m.invoke(null, bytes, mediaType);
                }
            }
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": [MP] create request body failed: " + t);
        }
        return null;
    }

    private static Object buildRequestWithBody(Object req, Object newBody, ClassLoader cl) {
        try {
            Object builder = XposedHelpers.callMethod(req, "newBuilder");
            String method = (String) XposedHelpers.callMethod(req, "method");
            XposedHelpers.callMethod(builder, "method", method, newBody);
            try {
                XposedHelpers.callMethod(builder, "removeHeader", "Content-Length");
            } catch (Throwable ignored) {
            }
            try {
                XposedHelpers.callMethod(builder, "removeHeader", "Content-Type");
            } catch (Throwable ignored) {
            }
            return XposedHelpers.callMethod(builder, "build");
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": [MP] build request failed: " + t);
            return null;
        }
    }

    private static String bodyFields(Object body) {
        try {
            StringBuilder sb = new StringBuilder();
            Class<?> c = body.getClass();
            while (c != null && c != Object.class) {
                for (java.lang.reflect.Field f : c.getDeclaredFields()) {
                    if (java.lang.reflect.Modifier.isStatic(f.getModifiers())) continue;
                    try {
                        f.setAccessible(true);
                        Object v = f.get(body);
                        if (v == null) continue;
                        if (v instanceof String) {
                            sb.append(f.getName()).append('=').append((CharSequence) v).append(" | ");
                        } else if (v instanceof byte[]) {
                            sb.append(f.getName()).append("=byte[").append(new String((byte[]) v, "UTF-8")).append("] | ");
                        } else if (v instanceof java.util.Collection || v instanceof java.util.Map) {
                            sb.append(f.getName()).append('=').append(v).append(" | ");
                        }
                    } catch (Throwable ignored) {
                    }
                }
                c = c.getSuperclass();
            }
            return sb.toString();
        } catch (Throwable t) {
            return "";
        }
    }

    /**
     * ViewRootImpl.windowFocusChanged(false) is the entry point that makes
     * Activity.onWindowFocusChanged(false) and view focus callbacks fire.
     */
    private void hookFocus(final String pkg, XC_LoadPackage.LoadPackageParam lpparam) {
        try {
            XposedHelpers.findAndHookMethod("android.view.ViewRootImpl", lpparam.classLoader,
                    "windowFocusChanged", boolean.class, new XC_MethodHook() {
                        @Override
                        protected void beforeHookedMethod(MethodHookParam param) {
                            if (param.args.length > 0 && Boolean.FALSE.equals(param.args[0])) {
                                param.args[0] = true;
                                XposedBridge.log(TAG + ": forced focus=true in " + pkg);
                            }
                        }
                    });
            XposedBridge.log(TAG + ": focus hook installed");
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": focus hook FAILED: " + t);
        }
    }

    /**
     * Keep a recent screenshot of Chaoxing's own window while the exam
     * MediaProjection is active. PixelCopy of the app window excludes the
     * ScreenMind overlay and system bars, and is available immediately at exam
     * start instead of waiting for the first 60s examkeeper upload.
     */
    private void hookSeedCapture(final String pkg, XC_LoadPackage.LoadPackageParam lpparam) {
        if (!pkg.equals("com.chaoxing.mobile")) return;
        try {
            XposedBridge.hookAllMethods(Activity.class, "onResume", new XC_MethodHook() {
                @Override
                protected void afterHookedMethod(MethodHookParam param) {
                    try {
                        if (param.thisObject instanceof Activity) {
                            seedActivity = (Activity) param.thisObject;
                            if (projectionActive) scheduleSeed(700);
                        }
                    } catch (Throwable ignored) {
                    }
                }
            });
            XposedBridge.hookAllMethods(Activity.class, "onPause", new XC_MethodHook() {
                @Override
                protected void beforeHookedMethod(MethodHookParam param) {
                    try {
                        if (seedActivity == param.thisObject) {
                            seedActivity = null;
                            stopSeedLoop();
                        }
                    } catch (Throwable ignored) {
                    }
                }
            });
            XposedBridge.log(TAG + ": [SEED] activity hooks installed");
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": [SEED] activity hooks FAILED: " + t);
        }
        try {
            XposedHelpers.findAndHookMethod(
                    "android.media.projection.MediaProjectionManager", lpparam.classLoader,
                    "getMediaProjection", int.class, android.content.Intent.class,
                    new XC_MethodHook() {
                        @Override
                        protected void afterHookedMethod(MethodHookParam param) {
                            try {
                                if (param.getThrowable() != null) return;
                                clearSeed();
                                lastExamkeeperImage = null;
                                projectionActive = true;
                                if (seedActivity != null) scheduleSeed(700);
                                XposedBridge.log(TAG + ": [SEED] projection started");
                            } catch (Throwable t) {
                                XposedBridge.log(TAG + ": [SEED] projection start failed: " + t);
                            }
                        }
                    });
            XposedBridge.log(TAG + ": [SEED] MediaProjectionManager hook installed");
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": [SEED] MediaProjectionManager hook FAILED: " + t);
        }
        try {
            XposedHelpers.findAndHookMethod(
                    "android.media.projection.MediaProjection", lpparam.classLoader,
                    "stop", new XC_MethodHook() {
                        @Override
                        protected void beforeHookedMethod(MethodHookParam param) {
                            try {
                                projectionActive = false;
                                stopSeedLoop();
                                XposedBridge.log(TAG + ": [SEED] projection stopped");
                            } catch (Throwable ignored) {
                            }
                        }
                    });
            XposedBridge.log(TAG + ": [SEED] MediaProjection stop hook installed");
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": [SEED] MediaProjection stop hook FAILED: " + t);
        }
    }

    /**
     * A ColorOS small window (ZoomWindow) takes the top-resumed state away from
     * the exam Activity (wm_on_top_resumed_lost_called) even though window focus
     * is already spoofed. Chaoxing treats that as "left the exam" (cx-log-exam
     * status:20). Force the callback to report top-resumed at both the Activity
     * and the ActivityThread dispatch level.
     */
    private void hookTopResumed(final String pkg, XC_LoadPackage.LoadPackageParam lpparam) {
        try {
            Class<?> activity = XposedHelpers.findClass("android.app.Activity", lpparam.classLoader);
            XposedBridge.hookAllMethods(activity, "onTopResumedActivityChanged", new XC_MethodHook() {
                @Override
                protected void beforeHookedMethod(MethodHookParam param) {
                    for (int i = 0; i < param.args.length; i++) {
                        if (Boolean.FALSE.equals(param.args[i])) {
                            param.args[i] = true;
                            XposedBridge.log(TAG + ": forced topResumed=true (Activity) in " + pkg);
                        }
                    }
                }
            });
            XposedBridge.log(TAG + ": topResumed(Activity) hook installed");
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": topResumed(Activity) hook FAILED: " + t);
        }

        try {
            Class<?> activityThread = XposedHelpers.findClass("android.app.ActivityThread", lpparam.classLoader);
            XposedBridge.hookAllMethods(activityThread, "handleTopResumedActivityChanged", new XC_MethodHook() {
                @Override
                protected void beforeHookedMethod(MethodHookParam param) {
                    for (int i = 0; i < param.args.length; i++) {
                        if (Boolean.FALSE.equals(param.args[i])) {
                            param.args[i] = true;
                            XposedBridge.log(TAG + ": forced topResumed=true (ActivityThread) in " + pkg);
                        }
                    }
                }
            });
            XposedBridge.log(TAG + ": topResumed(ActivityThread) hook installed");
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": topResumed(ActivityThread) hook FAILED: " + t);
        }
    }

    /**
     * Activity.performStop(boolean, String) calls onStop(); skip it so the
     * target does not see a background transition from Home/Recents.
     */
    private void hookStop(final String pkg, XC_LoadPackage.LoadPackageParam lpparam) {
        try {
            XposedHelpers.findAndHookMethod("android.app.Activity", lpparam.classLoader,
                    "performStop", boolean.class, String.class, new XC_MethodHook() {
                        @Override
                        protected void beforeHookedMethod(MethodHookParam param) {
                            param.setResult(null);
                            XposedBridge.log(TAG + ": performStop skipped in " + pkg);
                        }
                    });
            XposedBridge.log(TAG + ": stop hook installed");
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": stop hook FAILED: " + t);
        }
    }

    /**
     * The exam Activity's window requests HIDE_NON_SYSTEM_OVERLAY_WINDOWS, which
     * makes the system hide ScreenMind's TYPE_APPLICATION_OVERLAY panel above it.
     * The app sets the private flag numerically, so strip the bit whenever a
     * layout params object reaches our window.
     */
    private void hookOverlayHide(final String pkg, XC_LoadPackage.LoadPackageParam lpparam) {
        final int hideFlag = lookupHideFlag();
        if (hideFlag == 0) {
            XposedBridge.log(TAG + ": overlay hide hook skipped (flag unknown)");
            return;
        }
        XposedBridge.log(TAG + ": HIDE_NON_SYSTEM_OVERLAY_WINDOWS = 0x"
                + Integer.toHexString(hideFlag));

        try {
            Class<?> vri = XposedHelpers.findClass("android.view.ViewRootImpl", lpparam.classLoader);
            XC_MethodHook clear = new XC_MethodHook() {
                @Override
                protected void beforeHookedMethod(MethodHookParam param) {
                    for (Object a : param.args) {
                        if (a instanceof WindowManager.LayoutParams) {
                            clearFlag((WindowManager.LayoutParams) a, hideFlag, pkg);
                        }
                    }
                }
            };
            XposedBridge.hookAllMethods(vri, "setView", clear);
            XposedBridge.hookAllMethods(vri, "setLayoutParams", clear);
            XposedBridge.hookAllMethods(vri, "updateViewLayout", clear);
            XposedBridge.log(TAG + ": overlay hide hook installed");
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": overlay hide hook FAILED: " + t);
        }
    }

    /**
     * v1.1: strip FLAG_SECURE from the target app windows so system screenshots/recording work.
     * Self-written replacement for the unlicensed Simple Flag Secure Zygisk module; only
     * applies to apps in FocusCloak scope (com.chaoxing.mobile / com.example.mockexam).
     */
    private void hookFlagSecure(final String pkg, XC_LoadPackage.LoadPackageParam lpparam) {
        try {
            Class<?> windowCls = XposedHelpers.findClassIfExists("android.view.Window", lpparam.classLoader);
            if (windowCls != null) {
                XposedBridge.hookAllMethods(windowCls, "setFlags", new XC_MethodHook() {
                    @Override
                    protected void beforeHookedMethod(MethodHookParam param) {
                        try {
                            if (param.args.length >= 1 && param.args[0] instanceof Integer) {
                                int f = (Integer) param.args[0];
                                if ((f & WindowManager.LayoutParams.FLAG_SECURE) != 0) {
                                    param.args[0] = f & ~WindowManager.LayoutParams.FLAG_SECURE;
                                    XposedBridge.log(TAG + ": [FS] cleared FLAG_SECURE in Window.setFlags for " + pkg);
                                }
                            }
                        } catch (Throwable ignored) {
                        }
                    }
                });
                XposedBridge.hookAllMethods(windowCls, "addFlags", new XC_MethodHook() {
                    @Override
                    protected void beforeHookedMethod(MethodHookParam param) {
                        try {
                            if (param.args.length >= 1 && param.args[0] instanceof Integer) {
                                int f = (Integer) param.args[0];
                                if ((f & WindowManager.LayoutParams.FLAG_SECURE) != 0) {
                                    param.args[0] = f & ~WindowManager.LayoutParams.FLAG_SECURE;
                                    XposedBridge.log(TAG + ": [FS] cleared FLAG_SECURE in Window.addFlags for " + pkg);
                                }
                            }
                        } catch (Throwable ignored) {
                        }
                    }
                });
                XposedBridge.hookAllMethods(windowCls, "setAttributes", new XC_MethodHook() {
                    @Override
                    protected void beforeHookedMethod(MethodHookParam param) {
                        try {
                            for (Object a : param.args) {
                                if (a instanceof WindowManager.LayoutParams) {
                                    stripSecure((WindowManager.LayoutParams) a, pkg, "setAttributes");
                                }
                            }
                        } catch (Throwable ignored) {
                        }
                    }
                });
            }
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": [FS] Window flags hook FAILED: " + t);
        }
        try {
            Class<?> vri = XposedHelpers.findClass("android.view.ViewRootImpl", lpparam.classLoader);
            XC_MethodHook strip = new XC_MethodHook() {
                @Override
                protected void beforeHookedMethod(MethodHookParam param) {
                    for (Object a : param.args) {
                        if (a instanceof WindowManager.LayoutParams) {
                            stripSecure((WindowManager.LayoutParams) a, pkg, "ViewRootImpl");
                        }
                    }
                }
            };
            XposedBridge.hookAllMethods(vri, "setView", strip);
            XposedBridge.hookAllMethods(vri, "setLayoutParams", strip);
            XposedBridge.hookAllMethods(vri, "updateViewLayout", strip);
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": [FS] ViewRootImpl hook FAILED: " + t);
        }
        boolean surfaceDone = false;
        try {
            Class<?> sv = XposedHelpers.findClassIfExists("android.view.SurfaceView", lpparam.classLoader);
            if (sv != null) {
                XposedBridge.hookAllMethods(sv, "setSecure", new XC_MethodHook() {
                    @Override
                    protected void beforeHookedMethod(MethodHookParam param) {
                        try {
                            if (param.args.length >= 1 && param.args[0] instanceof Boolean
                                    && ((Boolean) param.args[0]).booleanValue()) {
                                param.args[0] = Boolean.FALSE;
                                XposedBridge.log(TAG + ": [FS] cleared SurfaceView.setSecure for " + pkg);
                            }
                        } catch (Throwable ignored) { }
                    }
                });
                surfaceDone = true;
            }
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": [FS] SurfaceView hook failed: " + t);
        }
        boolean captureCbDone = false;
        try {
            Class<?> actCls = XposedHelpers.findClassIfExists("android.app.Activity", lpparam.classLoader);
            if (actCls != null) {
                XposedBridge.hookAllMethods(actCls, "registerScreenCaptureCallback", new XC_MethodHook() {
                    @Override
                    protected void beforeHookedMethod(MethodHookParam param) {
                        param.setResult(null);
                        XposedBridge.log(TAG + ": [FS] swallowed registerScreenCaptureCallback for " + pkg);
                    }
                });
                captureCbDone = true;
            }
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": [FS] screen-capture callback hook failed: " + t);
        }
        boolean recCbDone = false;
        try {
            Class<?> wmi = XposedHelpers.findClassIfExists("android.view.WindowManagerImpl", lpparam.classLoader);
            if (wmi != null) {
                XposedBridge.hookAllMethods(wmi, "addScreenRecordingCallback", new XC_MethodHook() {
                    @Override
                    protected void beforeHookedMethod(MethodHookParam param) {
                        param.setResult(null);
                        XposedBridge.log(TAG + ": [FS] swallowed addScreenRecordingCallback for " + pkg);
                    }
                });
                recCbDone = true;
            }
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": [FS] screen-recording callback hook failed: " + t);
        }
        boolean wmgDone = false;
        try {
            Class<?> wmg = XposedHelpers.findClassIfExists("android.view.WindowManagerGlobal", lpparam.classLoader);
            if (wmg != null) {
                XC_MethodHook stripWmg = new XC_MethodHook() {
                    @Override
                    protected void beforeHookedMethod(MethodHookParam param) {
                        for (Object a : param.args) {
                            if (a instanceof WindowManager.LayoutParams) {
                                stripSecure((WindowManager.LayoutParams) a, pkg, "WindowManagerGlobal");
                            }
                        }
                    }
                };
                XposedBridge.hookAllMethods(wmg, "addView", stripWmg);
                XposedBridge.hookAllMethods(wmg, "updateViewLayout", stripWmg);
                wmgDone = true;
            }
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": [FS] WindowManagerGlobal hook failed: " + t);
        }
        boolean scDone = false;
        try {
            Class<?> tx = XposedHelpers.findClassIfExists("android.view.SurfaceControl$Transaction", lpparam.classLoader);
            if (tx != null) {
                XC_MethodHook dropBool = new XC_MethodHook() {
                    @Override
                    protected void beforeHookedMethod(MethodHookParam param) {
                        try {
                            for (int i = 0; i < param.args.length; i++) {
                                if (param.args[i] instanceof Boolean && ((Boolean) param.args[i]).booleanValue()) {
                                    param.args[i] = Boolean.FALSE;
                                }
                            }
                        } catch (Throwable ignored) { }
                    }
                };
                XposedBridge.hookAllMethods(tx, "setSkipScreenshot", dropBool);
                XposedBridge.hookAllMethods(tx, "setSecure", dropBool);
                scDone = true;
            }
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": [FS] SurfaceControl hook failed: " + t);
        }
        boolean sensDone = false;
        try {
            Class<?> viewCls = XposedHelpers.findClassIfExists("android.view.View", lpparam.classLoader);
            if (viewCls != null) {
                XposedBridge.hookAllMethods(viewCls, "setContentSensitivity", new XC_MethodHook() {
                    @Override
                    protected void beforeHookedMethod(MethodHookParam param) {
                        try {
                            if (param.args.length >= 1 && param.args[0] instanceof Integer) {
                                param.args[0] = Integer.valueOf(2); // CONTENT_SENSITIVITY_NOT_SENSITIVE
                            }
                        } catch (Throwable ignored) { }
                    }
                });
                sensDone = true;
            }
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": [FS] View contentSensitivity hook failed: " + t);
        }
        XposedBridge.log(TAG + ": [CAP] " + pkg + ".flagSecure = window+vri surface=" + surfaceDone
                + " screenCaptureCb=" + captureCbDone + " screenRecordCb=" + recCbDone
                + " wmg=" + wmgDone + " surfaceControl=" + scDone + " contentSensitivity=" + sensDone);
        XposedBridge.log(TAG + ": [FS] FLAG_SECURE strip hooks installed for " + pkg);
    }

    private static void stripSecure(WindowManager.LayoutParams lp, String pkg, String where) {
        try {
            if ((lp.flags & WindowManager.LayoutParams.FLAG_SECURE) != 0) {
                lp.flags &= ~WindowManager.LayoutParams.FLAG_SECURE;
                XposedBridge.log(TAG + ": [FS] cleared FLAG_SECURE (" + where + ") on " + lp.getTitle() + " in " + pkg);
            }
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": [FS] strip failed (" + where + "): " + t);
        }
    }
    private static int lookupHideFlag() {
        Class<?> lp = WindowManager.LayoutParams.class;
        try {
            java.lang.reflect.Field pf = lp.getDeclaredField("privateFlags");
            XposedBridge.log(TAG + ": privateFlags field present: " + pf.getType());
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": no privateFlags field: " + t);
        }
        try {
            for (java.lang.reflect.Field f : lp.getDeclaredFields()) {
                String n = f.getName();
                if (f.getType() == int.class
                        && java.lang.reflect.Modifier.isStatic(f.getModifiers())
                        && (n.contains("HIDE_NON_SYSTEM") || n.contains("HIDE_OVERLAY")
                        || n.contains("PRIVATE_FLAG"))) {
                    try {
                        f.setAccessible(true);
                        XposedBridge.log(TAG + ": candidate static int field " + n
                                + " = 0x" + Integer.toHexString(f.getInt(null)));
                    } catch (Throwable ignored) {
                    }
                }
            }
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": field scan failed: " + t);
        }
        String[] names = {"SYSTEM_FLAG_HIDE_NON_SYSTEM_OVERLAY_WINDOWS",
                "HIDE_NON_SYSTEM_OVERLAY_WINDOWS",
                "PRIVATE_FLAG_HIDE_NON_SYSTEM_OVERLAY_WINDOWS"};
        for (String name : names) {
            try {
                int v = XposedHelpers.getStaticIntField(lp, name);
                XposedBridge.log(TAG + ": using " + name + " = 0x" + Integer.toHexString(v));
                return v;
            } catch (Throwable ignored) {
            }
        }
        XposedBridge.log(TAG + ": hide flag lookup failed: no candidate name found");
        return 0;
    }

    private static void clearFlag(WindowManager.LayoutParams lp, int flag, String pkg) {
        try {
            int flags = XposedHelpers.getIntField(lp, "privateFlags");
            if ((flags & flag) != 0) {
                XposedHelpers.setIntField(lp, "privateFlags", flags & ~flag);
                XposedBridge.log(TAG + ": cleared HIDE_NON_SYSTEM_OVERLAY_WINDOWS on "
                        + lp.getTitle() + " in " + pkg);
            }
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": clear hide flag failed: " + t);
        }
    }

    private static boolean isMediaProjectionTarget(String pkg) {
        return "com.chaoxing.mobile".equals(pkg) || "com.example.captprobe".equals(pkg) || "com.cxrootkit.examcheck".equals(pkg);
    }

    private static boolean isTargetUid(int uid) {
        try {
            Class<?> at = Class.forName("android.app.ActivityThread");
            Object current = XposedHelpers.callStaticMethod(at, "currentActivityThread");
            if (current == null) return false;
            Object ctx = XposedHelpers.callMethod(current, "getSystemContext");
            if (!(ctx instanceof android.content.Context)) return false;
            String[] pkgs = ((android.content.Context) ctx).getPackageManager().getPackagesForUid(uid);
            if (pkgs == null) {
                XposedBridge.log(TAG + ": [MP] no packages for uid " + uid);
                return false;
            }
            boolean hit = false;
            for (String p : pkgs) {
                if (isMediaProjectionTarget(p)) { hit = true; break; }
            }
            if (!hit) {
                XposedBridge.log(TAG + ": [MP] non-target uid " + uid + " -> "
                        + java.util.Arrays.toString(pkgs));
            }
            return hit;
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": [MP] resolve uid failed: " + t);
        }
        return false;
    }

    private static volatile boolean systemUiHooksDone = false;

    private void hookSystemUi(XC_LoadPackage.LoadPackageParam lpparam) {
        final ClassLoader cl = lpparam.classLoader;
        final int sdk = android.os.Build.VERSION.SDK_INT;
        if (systemUiHooksDone) { XposedBridge.log(TAG + ": [CAP] systemui hooks already installed in this process, skip"); return; }
        XposedBridge.log(TAG + ": [CAP] systemui boot: sdk=" + sdk + " device="
                + android.os.Build.MANUFACTURER + "/" + android.os.Build.MODEL
                + " display=" + android.os.Build.DISPLAY);
        if (sdk < 34) {
            XposedBridge.log(TAG + ": [CAP] systemui.mp = SKIP (sdk<34; whole-screen MediaProjection by default)");
            return;
        }
        try {
            Class<?> permissionClass = firstClass(cl,
                    "com.android.systemui.mediaprojection.permission.MediaProjectionPermissionActivity",
                    "com.android.systemui.mediaprojection.MediaProjectionPermissionActivity",
                    "com.android.systemui.media.MediaProjectionPermissionActivity");
            if (permissionClass == null) {
                for (String n : discoverClassNames(cl, "MediaProjectionPermissionActivity")) {
                    Class<?> c = XposedHelpers.findClassIfExists(n, cl);
                    if (c != null) { permissionClass = c; XposedBridge.log(TAG + ": [CAP] systemui.mp class by scan: " + n); break; }
                }
            }
            Class<?> projectionClass = XposedHelpers.findClassIfExists(
                    "android.media.projection.IMediaProjection", cl);
            if (permissionClass == null || projectionClass == null) {
                XposedBridge.log(TAG + ": [CAP] systemui.mp = ABSENT (permissionClass=" + permissionClass
                        + ", projection=" + projectionClass + ")");
                return;
            }

            // --- optional: force the "entire screen" branch (AOSP 14+ ScreenShareOption flow) ---
            Class<?> delegateClass = firstClass(cl,
                    "com.android.systemui.mediaprojection.permission.BaseMediaProjectionPermissionDialogDelegate",
                    "com.android.systemui.mediaprojection.permission.MediaProjectionPermissionDialogDelegate");
            if (delegateClass == null) {
                for (String n : discoverClassNames(cl, "MediaProjectionPermissionDialogDelegate")) {
                    Class<?> c = XposedHelpers.findClassIfExists(n, cl);
                    if (c != null) { delegateClass = c; break; }
                }
            }
            Class<?> optionClass = firstClass(cl,
                    "com.android.systemui.mediaprojection.permission.ScreenShareOption");
            if (optionClass == null) {
                for (String n : discoverClassNames(cl, "ScreenShareOption")) {
                    Class<?> c = XposedHelpers.findClassIfExists(n, cl);
                    if (c != null) { optionClass = c; break; }
                }
            }
            boolean modeHooked = false;
            if (delegateClass != null && optionClass != null) {
                try {
                    java.lang.reflect.Constructor<?> ctor = null;
                    for (java.lang.reflect.Constructor<?> c : optionClass.getDeclaredConstructors()) {
                        Class<?>[] p = c.getParameterTypes();
                        if (p.length == 7 && p[0] == int.class && p[5] == String.class && p[6] == String.class) {
                            ctor = c; break;
                        }
                    }
                    if (ctor == null) {
                        for (java.lang.reflect.Constructor<?> c : optionClass.getDeclaredConstructors()) {
                            Class<?>[] p = c.getParameterTypes();
                            if (p.length >= 2 && p[0] == int.class && p[p.length - 1] == String.class && p[p.length - 2] == String.class) {
                                ctor = c; break;
                            }
                        }
                    }
                    if (ctor == null) throw new NoSuchMethodException("no suitable ScreenShareOption ctor");
                    ctor.setAccessible(true);
                    final java.lang.reflect.Constructor<?> fctor = ctor;
                    XposedHelpers.findAndHookMethod(delegateClass, "getSelectedScreenShareOption", new XC_MethodHook() {
                        @Override
                        protected void beforeHookedMethod(MethodHookParam param) {
                            try {
                                int uid = XposedHelpers.getIntField(param.thisObject, "hostUid");
                                if (!isTargetUid(uid)) return;
                                Class<?>[] pt = fctor.getParameterTypes();
                                Object[] oa = new Object[pt.length];
                                for (int i = 0; i < pt.length; i++) {
                                    if (pt[i] == int.class) oa[i] = Integer.valueOf(i == 0 ? 1 : 0);
                                    else if (pt[i] == boolean.class) oa[i] = Boolean.FALSE;
                                    else oa[i] = null;
                                }
                                param.setResult(fctor.newInstance(oa));
                                XposedBridge.log(TAG + ": [MP] forced mode=1 for uid=" + uid);
                            } catch (Throwable t) {
                                XposedBridge.log(TAG + ": [MP] force mode failed: " + t);
                            }
                        }
                    });
                    modeHooked = true;
                } catch (Throwable t) {
                    XposedBridge.log(TAG + ": [MP] mode hook failed: " + t);
                }
            }

            boolean finishHooked = false;
            try {
                XposedHelpers.findAndHookMethod(permissionClass, "finish", int.class, projectionClass,
                        new XC_MethodHook() {
                            @Override
                            protected void beforeHookedMethod(MethodHookParam param) {
                                try {
                                    Object act = param.thisObject;
                                    Object pkgObj = XposedHelpers.getObjectField(act, "mPackageName");
                                    String pkg = pkgObj == null ? null : pkgObj.toString();
                                    if (!isMediaProjectionTarget(pkg)) return;
                                    Object proj = param.args[1];
                                    if (proj == null) return;
                                    int taskId = ((Activity) act).getTaskId();
                                    Class<?> cookieCls = XposedHelpers.findClass(
                                            "android.app.ActivityOptions$LaunchCookie", cl);
                                    java.lang.reflect.Constructor<?> ctor = cookieCls.getDeclaredConstructor(String.class);
                                    ctor.setAccessible(true);
                                    Object cookie = ctor.newInstance("focuscloak_force");
                                    XposedHelpers.callMethod(proj, "setLaunchCookie", cookie);
                                    XposedHelpers.callMethod(proj, "setTaskId", taskId);
                                    boolean review = XposedHelpers.getBooleanField(act, "mReviewGrantedConsentRequired");
                                    if (review && ((Integer) param.args[0]).intValue() != -1) {
                                        param.args[0] = 2;
                                    }
                                    XposedBridge.log(TAG + ": [MP] forced task session pkg=" + pkg
                                            + " taskId=" + taskId + " review=" + review);
                                } catch (Throwable t) {
                                    XposedBridge.log(TAG + ": [MP] force task session failed: " + t);
                                }
                            }
                        });
                finishHooked = true;
            } catch (Throwable t) {
                XposedBridge.log(TAG + ": [MP] finish hook failed: " + t);
            }

            boolean clickHooked = false;
            try {
                XposedHelpers.findAndHookMethod(permissionClass, "onCreate", Bundle.class,
                        new XC_MethodHook() {
                            @Override
                            protected void afterHookedMethod(MethodHookParam param) {
                                try {
                                    final Object act = param.thisObject;
                                    Object pkgObj = XposedHelpers.getObjectField(act, "mPackageName");
                                    final String pkg = pkgObj == null ? null : pkgObj.toString();
                                    if (!isMediaProjectionTarget(pkg)) return;
                                    final Handler h = new Handler(Looper.getMainLooper());
                                    h.postDelayed(new Runnable() {
                                        int attempt = 0;

                                        @Override
                                        public void run() {
                                            try {
                                                if (act instanceof Activity && ((Activity) act).isFinishing()) return;
                                                Object dialog = XposedHelpers.getObjectField(act, "mDialog");
                                                if (dialog != null
                                                        && (Boolean) XposedHelpers.callMethod(dialog, "isShowing")) {
                                                    Object delegate = XposedHelpers.getObjectField(dialog, "delegate");
                                                    Object binder = delegate == null ? null
                                                            : XposedHelpers.getObjectField(delegate, "viewBinder");
                                                    Object start = binder == null ? null
                                                            : XposedHelpers.getObjectField(binder, "startButton");
                                                    if (start instanceof View && ((View) start).isEnabled()) {
                                                        ((View) start).performClick();
                                                        XposedBridge.log(TAG + ": [MP] auto-clicked start button for " + pkg);
                                                        return;
                                                    }
                                                }
                                                if (++attempt < 6) h.postDelayed(this, 500);
                                            } catch (Throwable t) {
                                                XposedBridge.log(TAG + ": [MP] auto-click failed: " + t);
                                            }
                                        }
                                    }, 500);
                                } catch (Throwable t) {
                                    XposedBridge.log(TAG + ": [MP] onCreate hook failed: " + t);
                                }
                            }
                        });
                clickHooked = true;
            } catch (Throwable t) {
                XposedBridge.log(TAG + ": [MP] onCreate hook failed: " + t);
            }

            XposedBridge.log(TAG + ": [CAP] systemui.mp = class=" + permissionClass.getName()
                    + " mode=" + modeHooked + " finish=" + finishHooked + " autoclick=" + clickHooked);
            systemUiHooksDone = true;
            discoverClassNames(cl, "MediaProjectionPermissionActivity");
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": [MP] SystemUI hook install FAILED: " + t);
        }
    }
    /* ---------- IME spoof (2026-12-28, lazy context) ---------- */
    private static final Object IME_LOCK = new Object();
    private static volatile String imeIdCache;
    private static volatile android.view.inputmethod.InputMethodInfo imeInfoCache;

    private void hookIme(final String pkg, XC_LoadPackage.LoadPackageParam lpparam) {
        if (!pkg.equals("com.chaoxing.mobile") && !pkg.equals("com.cxrootkit.examcheck")) return;
        final ClassLoader cl = lpparam.classLoader;
        try {
            XC_MethodHook secureHook = new XC_MethodHook() {
                @Override
                protected void beforeHookedMethod(MethodHookParam param) {
                    try {
                        if (param.args.length >= 2 && "default_input_method".equals(param.args[1])) {
                            String id = imeIdLazy();
                            if (id != null) {
                                param.setResult(id);
                                XposedBridge.log(TAG + ": [IME] default_input_method -> chaoxing (" + id + ")");
                            }
                        }
                    } catch (Throwable ignored) { }
                }
                @Override
                protected void afterHookedMethod(MethodHookParam param) {
                    try {
                        if (param.args.length >= 2 && "enabled_input_methods".equals(param.args[1])) {
                            String id = imeIdLazy();
                            if (id == null) return;
                            String v = (String) param.getResult();
                            if (v == null) v = "";
                            if (!v.contains(id)) {
                                v = v.isEmpty() ? id : v + ":" + id;
                                param.setResult(v);
                                XposedBridge.log(TAG + ": [IME] enabled_input_methods += chaoxing");
                            }
                        }
                    } catch (Throwable ignored) { }
                }
            };
            XposedHelpers.findAndHookMethod("android.provider.Settings$Secure", cl,
                    "getString", android.content.ContentResolver.class, String.class, secureHook);
            try {
                XposedHelpers.findAndHookMethod("android.provider.Settings$Secure", cl,
                        "getStringForUser", android.content.ContentResolver.class, String.class, int.class, secureHook);
            } catch (Throwable t) {
                XposedBridge.log(TAG + ": [IME] getStringForUser hook skipped: " + t);
            }
            XposedBridge.log(TAG + ": [IME] Settings.Secure hooks installed (lazy)");

            Class<?> immCls = XposedHelpers.findClassIfExists("android.view.inputmethod.InputMethodManager", cl);
            if (immCls == null) return;

            XC_MethodHook listHook = new XC_MethodHook() {
                @Override
                protected void afterHookedMethod(MethodHookParam param) {
                    try {
                        Object res = param.getResult();
                        java.util.List<Object> out = new java.util.ArrayList<Object>();
                        if (res instanceof java.util.List) {
                            for (Object o : (java.util.List<?>) res) out.add(o);
                        }
                        android.view.inputmethod.InputMethodInfo cx = pickChaoxing(out);
                        if (cx != null) {
                            imeInfoCache = cx;
                            if (imeIdCache == null) imeIdCache = cx.getId();
                            return;
                        }
                        android.view.inputmethod.InputMethodInfo full = imeInfoCache;
                        if (full == null) {
                            try {
                                Object all = XposedHelpers.callMethod(param.thisObject, "getInputMethodList");
                                if (all instanceof java.util.List) full = pickChaoxing((java.util.List<?>) all);
                            } catch (Throwable ignored) { }
                        }
                        if (full == null) return;
                        imeInfoCache = full;
                        if (imeIdCache == null) imeIdCache = full.getId();
                        if ("getInputMethodList".equals(param.method.getName())) {
                            out.add(full);
                        } else {
                            out.add(0, full);
                        }
                        param.setResult(out);
                        XposedBridge.log(TAG + ": [IME] " + param.method.getName() + " += chaoxing");
                    } catch (Throwable ignored) { }
                }
            };
            XposedBridge.hookAllMethods(immCls, "getEnabledInputMethodList", listHook);
            XposedBridge.hookAllMethods(immCls, "getInputMethodList", listHook);
            try {
                XposedBridge.hookAllMethods(immCls, "getCurrentInputMethodSubtype", new XC_MethodHook() {
                    @Override
                    protected void afterHookedMethod(MethodHookParam param) {
                        try {
                            if (param.getResult() != null) return;
                            android.view.inputmethod.InputMethodInfo info = imeInfoCache;
                            if (info == null) { imeIdLazy(); info = imeInfoCache; }
                            if (info == null) return;
                            java.util.List<?> subs = (java.util.List<?>) XposedHelpers.callMethod(param.thisObject,
                                    "getEnabledInputMethodSubtypeList", info, true);
                            if (subs != null && !subs.isEmpty()) {
                                param.setResult(subs.get(0));
                                XposedBridge.log(TAG + ": [IME] subtype -> chaoxing");
                            }
                        } catch (Throwable ignored) { }
                    }
                });
            } catch (Throwable t) {
                XposedBridge.log(TAG + ": [IME] subtype hook skipped: " + t);
            }
            XposedBridge.log(TAG + ": [IME] InputMethodManager hooks installed");
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": [IME] hook FAILED: " + t);
        }
    }

    private static android.content.Context currentAppCtx() {
        android.content.Context ctx = null;
        try { ctx = android.app.AndroidAppHelper.currentApplication(); } catch (Throwable ignored) { }
        if (ctx == null) {
            try {
                ctx = (android.content.Context) Class.forName("android.app.ActivityThread")
                        .getMethod("currentApplication").invoke(null);
            } catch (Throwable ignored) { }
        }
        return ctx;
    }

    private static android.view.inputmethod.InputMethodInfo pickChaoxing(java.util.List<?> l) {
        if (l == null) return null;
        for (Object o : l) {
            if (o instanceof android.view.inputmethod.InputMethodInfo
                    && "com.chaoxing.mobile".equals(((android.view.inputmethod.InputMethodInfo) o).getPackageName())) {
                return (android.view.inputmethod.InputMethodInfo) o;
            }
        }
        return null;
    }

    private static String imeIdLazy() {
        if (imeIdCache != null) return imeIdCache;
        synchronized (IME_LOCK) {
            if (imeIdCache != null) return imeIdCache;
            android.content.Context ctx = currentAppCtx();
            if (ctx == null) return null;
            try {
                android.view.inputmethod.InputMethodManager imm = (android.view.inputmethod.InputMethodManager)
                        ctx.getSystemService(android.content.Context.INPUT_METHOD_SERVICE);
                if (imm != null) {
                    android.view.inputmethod.InputMethodInfo cx = pickChaoxing(imm.getInputMethodList());
                    if (cx != null) {
                        imeInfoCache = cx;
                        imeIdCache = cx.getId();
                        XposedBridge.log(TAG + ": [IME] chaoxing imeId = " + imeIdCache);
                        return imeIdCache;
                    }
                }
            } catch (Throwable t) {
                XposedBridge.log(TAG + ": [IME] IMM lookup failed: " + t);
            }
            try {
                android.content.pm.PackageManager pm = ctx.getPackageManager();
                java.util.List<android.content.pm.ResolveInfo> rs = pm.queryIntentServices(
                        new android.content.Intent("android.view.InputMethod"), 0);
                if (rs != null) {
                    for (android.content.pm.ResolveInfo r : rs) {
                        if (r.serviceInfo != null && "com.chaoxing.mobile".equals(r.serviceInfo.packageName)) {
                            imeIdCache = r.serviceInfo.packageName + "/" + r.serviceInfo.name;
                            XposedBridge.log(TAG + ": [IME] chaoxing imeId (PM) = " + imeIdCache);
                            return imeIdCache;
                        }
                    }
                }
            } catch (Throwable t) {
                XposedBridge.log(TAG + ": [IME] PM lookup failed: " + t);
            }
            XposedBridge.log(TAG + ": [IME] chaoxing IME not found");
            return null;
        }
    }

    /* ---------- multi-ROM class discovery helpers (2026-12-28) ---------- */
    private static Class<?> firstClass(ClassLoader cl, String... names) {
        for (String n : names) {
            try {
                Class<?> c = XposedHelpers.findClassIfExists(n, cl);
                if (c != null) {
                    XposedBridge.log(TAG + ": [CAP] class resolved: " + n);
                    return c;
                }
            } catch (Throwable ignored) { }
        }
        return null;
    }

    private static Object getFieldRecursive(Object o, String name) {
        if (o == null) return null;
        for (Class<?> c = o.getClass(); c != null; c = c.getSuperclass()) {
            try {
                java.lang.reflect.Field f = c.getDeclaredField(name);
                f.setAccessible(true);
                return f.get(o);
            } catch (Throwable ignored) { }
        }
        return null;
    }

    private static java.util.List<String> discoverClassNames(ClassLoader cl, String contains) {
        java.util.List<String> out = new java.util.ArrayList<String>();
        try {
            Object pathList = getFieldRecursive(cl, "pathList");
            Object elements = getFieldRecursive(pathList, "dexElements");
            if (elements instanceof Object[]) {
                for (Object el : (Object[]) elements) {
                    Object dexFile = getFieldRecursive(el, "dexFile");
                    if (dexFile == null) continue;
                    Object en = XposedHelpers.callMethod(dexFile, "entries");
                    if (!(en instanceof java.util.Enumeration)) continue;
                    java.util.Enumeration<?> e = (java.util.Enumeration<?>) en;
                    while (e.hasMoreElements()) {
                        String n = String.valueOf(e.nextElement());
                        if (n.contains(contains)) out.add(n);
                    }
                }
            }
            XposedBridge.log(TAG + ": [CAP] dex scan '" + contains + "' -> " + out);
        } catch (Throwable t) {
            XposedBridge.log(TAG + ": [CAP] dex scan '" + contains + "' failed: " + t);
        }
        return out;
    }
}
