/*
 * balatro-dualscreen-thor
 * Copyright (C) 2026  balatro-dualscreen-thor contributors
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <https://www.gnu.org/licenses/>.
 */

package com.balatro.dualscreen;

import android.content.pm.ActivityInfo;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.os.Process;
import android.os.VibrationEffect;
import android.os.Vibrator;
import android.util.Log;
import android.view.Display;
import android.view.Surface;
import android.view.Window;
import android.view.WindowManager;
import androidx.annotation.Keep;
import com.balatro.dualscreen.companion.CompanionDisplayManager;
import com.balatro.dualscreen.companion.CompanionEventQueue;
import com.balatro.dualscreen.companion.CompanionSnapshot;
import java.io.File;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import org.love2d.android.GameActivity;
/**
 * The game activity, subclassed so this project has somewhere to own the
 * secondary display without editing love-android's own GameActivity.
 *
 * Everything about running the game - native library loading, the embedded
 * game.love, SDL's lifecycle - is inherited untouched. This class adds only
 * the dual-screen companion and the lifecycle signals it needs.
 *
 * The foreground rule is `activityResumed && windowFocused`, not resume alone.
 * That is lifted from BanjoRecomp (BanjoSDLActivity.java:312) and it is not a
 * refinement - the gap is observable on this device:
 *
 *     FOREGROUND resumed=true focused=false  ->  dismissed
 *     FOREGROUND resumed=true focused=true   ->  shown on displayId=4
 *
 * An activity resumes before it gains focus. Gating on onResume alone shows
 * the Presentation during that window and never corrects it, which on task
 * switch leaves it stranded over the launcher.
 */
public class BalatroActivity extends GameActivity {
    private static final String TAG = "BalatroDS";

    private boolean activityResumed;
    private boolean windowFocused;

    private CompanionDisplayManager companion;
    private PowerManager.OnThermalStatusChangedListener thermalListener;

    /**
     * Static, because JNI resolves these against the activity's class via
     * SDL_AndroidGetActivity() -> GetObjectClass() -> GetStaticMethodID().
     * That is the pattern from BanjoRecomp recomp_api.cpp:256; see
     * love/src/jni/lua-modules/dsbridge/dsbridge.c.
     *
     * @Keep matters: love-android's release build sets minifyEnabled true, and
     * R8 cannot see a call site for a method only ever reached from native
     * code. Without it these are stripped and the bridge silently dies in
     * release but works in debug.
     */
    private static volatile BalatroActivity instance;
    private static final CompanionEventQueue EVENTS = new CompanionEventQueue();
    private static final Handler UI = new Handler(Looper.getMainLooper());

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        Log.i(TAG, "onCreate");
        super.onCreate(savedInstanceState);

        instance = this;
        ensureExternalSaveDir();
        companion = new CompanionDisplayManager(this);
        // Debug: exercise the single-screen null path on a device whose second
        // panel cannot be detached. See CompanionDisplayManager.
        if (getIntent() != null
                && getIntent().getBooleanExtra("ds_force_no_secondary", false)) {
            Log.i(TAG, "ds_force_no_secondary set - pretending there is one screen");
            companion.setForceNoSecondaryDisplay(true);
        }
        companion.start();
        registerThermalMonitor();
    }

    private void registerThermalMonitor() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            return;
        }
        try {
            final PowerManager pm = (PowerManager) getSystemService(POWER_SERVICE);
            if (pm == null) {
                return;
            }
            updateThermalStatus(pm.getCurrentThermalStatus());
            thermalListener = new PowerManager.OnThermalStatusChangedListener() {
                @Override
                public void onThermalStatusChanged(int status) {
                    updateThermalStatus(status);
                }
            };
            pm.addThermalStatusListener(thermalListener);
        } catch (Exception e) {
            Log.w(TAG, "thermal listener setup failed", e);
        }
    }

    private void unregisterThermalMonitor() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || thermalListener == null) {
            return;
        }
        try {
            PowerManager pm = (PowerManager) getSystemService(POWER_SERVICE);
            if (pm != null) {
                pm.removeThermalStatusListener(thermalListener);
            }
        } catch (Exception e) {
            Log.w(TAG, "thermal listener teardown failed", e);
        }
        thermalListener = null;
    }

    private static void updateThermalStatus(int status) {
        synchronized (SURFACE_CTRL) {
            SURFACE_CTRL.putInt(16, status);
        }
        Log.i(TAG, "thermal status=" + status);
    }

    /**
     * Create the external save directory before the engine starts.
     *
     * Balatro's conf sets externalstorage = true, so LOVE saves to
     * getExternalFilesDir()/save/<identity>. It creates that with a plain
     * non-recursive ::mkdir (love/src/common/android.cpp), and nothing ever
     * creates the "save" parent: createStorageDirectories() only makes the
     * INTERNAL one. On a fresh install the parent is therefore missing, the
     * mkdir fails with ENOENT, and the game runs but cannot save:
     *
     *   Error: Could not create save directory
     *   /storage/emulated/0/Android/data/<pkg>/files/save/balatro-game!
     *
     * Existing installs hid this because the directory survived from an
     * earlier build; only a clean install exposes it. Creating it here, as
     * the app rather than as root or shell, also gets the ownership right.
     */
    private void ensureExternalSaveDir() {
        try {
            java.io.File ext = getExternalFilesDir(null);
            if (ext == null) {
                Log.w(TAG, "no external files dir; saves may not persist");
                return;
            }
            File save = new File(ext, "save");
            if (!save.isDirectory() && !save.mkdirs()) {
                Log.w(TAG, "could not create save dir " + save);
            }
        } catch (Exception e) {
            Log.w(TAG, "save dir setup failed", e);
        }
    }

    @Override
    public void onResume() {
        super.onResume();
        activityResumed = true;
        Log.i(TAG, "onResume");
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            try {
                PowerManager pm = (PowerManager) getSystemService(POWER_SERVICE);
                if (pm != null) {
                    updateThermalStatus(pm.getCurrentThermalStatus());
                }
            } catch (Exception ignored) {}
        }
        updateForeground();
    }

    @Override
    protected void onPause() {
        activityResumed = false;
        Log.i(TAG, "onPause");
        updateForeground();
        super.onPause();
    }

    @Override
    public void onWindowFocusChanged(boolean hasFocus) {
        windowFocused = hasFocus;
        Log.i(TAG, "onWindowFocusChanged hasFocus=" + hasFocus);
        updateForeground();
        super.onWindowFocusChanged(hasFocus);
    }

    @Override
    protected void onDestroy() {
        Log.i(TAG, "onDestroy");
        if (instance == this) {
            instance = null;
        }
        EVENTS.clear();
        unregisterThermalMonitor();
        if (companion != null) {
            companion.stop();
            companion = null;
        }
        super.onDestroy();

        // Die with the activity, so the next launch starts a fresh process.
        //
        // On the in-game Quit button, SDL ends the native thread and finishes
        // the activity, but Android keeps the empty process cached -- and
        // neither LOVE nor SDL can survive a second run in it. Observed
        // directly: relaunching into the cached process fails with
        //   [love "boot.lua"]:48: Failed to initialize filesystem: already
        //   initialized
        // and the app hangs until the user force-stops it. This is vanilla
        // behaviour too; killing the process
        // once the activity is torn down is the standard SDL-app fix, and by
        // this point everything -- companion display included -- is already
        // shut down.
        Process.killProcess(Process.myPid());
    }

    /** Single place that decides whether the companion display should be up. */
    private void updateForeground() {
        boolean foreground = activityResumed && windowFocused;
        Log.i(TAG, "foreground=" + foreground
                + " (resumed=" + activityResumed + " focused=" + windowFocused + ")");
        if (companion != null) {
            companion.setAppForeground(foreground);
        }
    }

    /**
     * Boot from the ON-DEVICE ASSEMBLED game when one exists.
     *
     * getGamePath() -- called lazily from the SDL thread -- routes through
     * this method in the embed flavour. Preference order:
     *
     *   1. the embedded assets/game.love (developer builds, freshest);
     *   2. getFilesDir()/balatro-game.love, assembled by SetupActivity from
     *      the user's own Balatro copy (release builds ship no game at all).
     *
     * Embedded-first matters when a dev APK is installed over a release
     * install: the assembled game survives in files/, and preferring it
     * would silently shadow the build under test.
     */
    @Override
    protected void copyGameInsideArchive() {
        super.copyGameInsideArchive();
        if (gamePath == null || gamePath.length() == 0) {
            File assembled = GameAssembler.assembled(this);
            if (assembled != null) {
                gamePath = assembled.getAbsolutePath();
                storagePermissionUnnecessary = true;
                Log.i(TAG, "booting assembled game: " + gamePath);
            }
        }
    }

    // --- native bridge (called from the LOVE/SDL thread, not the UI thread) ---

    /**
     * Lua -> Java. Receives a serialised snapshot and routes it to the
     * companion display.
     *
     * Marshals to the UI thread because it touches a View. Returns immediately
     * so the game thread never blocks on the second screen; a slow or absent
     * companion must not cost frames on screen 1.
     */
    /**
     * THE ROTATION FIX. SDL re-requests the screen orientation AT RUNTIME from
     * its orientation hint -- SDLActivity.setOrientationBis picks
     * SCREEN_ORIENTATION_SENSOR_LANDSCAPE or FULL_SENSOR (SDLActivity.java:
     * 994-1030) -- and the SENSOR_* orientations BYPASS the user's rotation
     * lock. That is why the top screen rotated on physical rotation despite
     * the manifest's android:screenOrientation="landscape", despite
     * auto-rotate being off, and why driving `settings put system
     * user_rotation` over adb never reproduced it: sensor orientations ignore
     * that setting entirely.
     *
     * This game is landscape, on this device, always. Whatever SDL asks for,
     * request plain locked LANDSCAPE.
     */
    @Override
    public void setOrientationBis(int w, int h, boolean resizable, String hint) {
        Log.i(TAG, "orientation: SDL asked (hint=" + hint + "); forcing locked landscape");
        setRequestedOrientation(ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE);
    }

    // ------------------------------------------------------------------
    // Joystick LED bridge. Constructed once; every call is a no-op on
    // hardware without the vendor service.
    // ------------------------------------------------------------------

    private static ThorLeds leds;

    private static ThorLeds ensureLeds() {
        ThorLeds l = leds;
        if (l == null) {
            synchronized (BalatroActivity.class) {
                if (leds == null) leds = new ThorLeds();
                l = leds;
            }
        }
        return l;
    }

    @Keep
    public static boolean areLedsAvailableFromNative() {
        return ensureLeds().isAvailable();
    }

    @Keep
    public static void setLedsFromNative(final int r, final int g, final int b) {
        ensureLeds().setColor(r, g, b);
    }

    @Keep
    public static boolean hasVibratorFromNative() {
        final BalatroActivity self = instance;
        if (self == null) {
            return false;
        }
        try {
            Vibrator v = (Vibrator) self.getSystemService(VIBRATOR_SERVICE);
            return v != null && v.hasVibrator();
        } catch (Exception e) {
            return false;
        }
    }

    @Keep
    public static void vibrateFromNative(final int ms, final int amplitude) {
        final BalatroActivity self = instance;
        if (self == null || ms <= 0) {
            return;
        }
        try {
            Vibrator v = (Vibrator) self.getSystemService(VIBRATOR_SERVICE);
            if (v == null || !v.hasVibrator()) {
                return;
            }
            int dur = Math.min(Math.max(ms, 1), 200);
            int amp = (amplitude <= 0)
                    ? VibrationEffect.DEFAULT_AMPLITUDE
                    : Math.min(Math.max(amplitude, 1), 255);
            v.vibrate(VibrationEffect.createOneShot(dur, amp));
        } catch (Exception e) {
            Log.w(TAG, "vibrate failed", e);
        }
    }

    @Keep
    public static void setTargetFpsFromNative(final int targetHz) {
        final BalatroActivity self = instance;
        if (self == null || targetHz <= 0) {
            return;
        }
        UI.post(new Runnable() {
            @Override public void run() {
                // Only switch Display.Mode on the primary GL window (display 0).
                // Display 2 is a passive View updated when LOVE pushes frames,
                // and changing preferredDisplayModeId on a Presentation fires
                // DisplayListener.onDisplayChanged on the secondary display.
                applyWindowRefreshRate(self.getWindow(), targetHz);
            }
        });
    }

    public static void applyWindowRefreshRate(Window window, int targetHz) {
        applyWindowRefreshRate(window, null, targetHz);
    }

    /** Pick the hardware Display.Mode matching current resolution closest to targetHz. */
    public static void applyWindowRefreshRate(Window window, Display explicitDisplay, int targetHz) {
        if (window == null || targetHz <= 0) {
            return;
        }
        try {
            Display d = explicitDisplay != null
                    ? explicitDisplay
                    : window.getDecorView().getDisplay();
            if (d == null) {
                return;
            }
            Display.Mode current = d.getMode();
            Display.Mode[] modes = d.getSupportedModes();
            if (current == null || modes == null || modes.length == 0) {
                return;
            }
            Display.Mode best = null;
            float bestDiff = Float.MAX_VALUE;
            for (Display.Mode m : modes) {
                if (m.getPhysicalWidth() == current.getPhysicalWidth()
                        && m.getPhysicalHeight() == current.getPhysicalHeight()) {
                    float diff = Math.abs(m.getRefreshRate() - targetHz);
                    if (diff < bestDiff) {
                        bestDiff = diff;
                        best = m;
                    }
                }
            }
            WindowManager.LayoutParams lp = window.getAttributes();
            boolean changed = false;
            if (best != null && lp.preferredDisplayModeId != best.getModeId()) {
                lp.preferredDisplayModeId = best.getModeId();
                changed = true;
            }
            if (Math.abs(lp.preferredRefreshRate - targetHz) > 0.5f) {
                lp.preferredRefreshRate = (float) targetHz;
                changed = true;
            }
            if (changed) {
                window.setAttributes(lp);
                Log.i(TAG, "display " + d.getDisplayId() + " targetHz=" + targetHz
                        + (best != null ? " modeId=" + best.getModeId()
                        + " (" + best.getRefreshRate() + "Hz)" : ""));
            }
        } catch (Exception e) {
            Log.w(TAG, "applyWindowRefreshRate failed", e);
        }
    }

    @Keep
    public static void pushSnapshotFromNative(String wire) {
        final BalatroActivity self = instance;
        if (self == null) {
            return;
        }
        UI.post(new Runnable() {
            @Override public void run() {
                if (self.companion != null) {
                    self.companion.updateSnapshot(CompanionSnapshot.parse(wire));
                }
            }
        });
    }

    /** Java -> Lua. Drains one semantic event, or null when the queue is empty. */
    @Keep
    public static String pollEventFromNative() {
        return EVENTS.poll();
    }

    /**
     * Whether a companion Presentation is currently up. This is what Lua's
     * DS.active derives from, so a device with one screen reports false and the
     * overlay keeps to its single-screen path.
     */
    @Keep
    public static boolean isCompanionShowingFromNative() {
        final BalatroActivity self = instance;
        return self != null && self.companion != null && self.companion.isShowing();
    }

    // ------------------------------------------------------------------
    // The zero-copy frame path.
    //
    // The byte[] route below cost, per push: a 5.2 MB Java allocation
    // (NewByteArray), a JNI copy into it, a copy into the direct buffer, and
    // a copy into the Bitmap -- at ~50 pushes/s, hundreds of MB/s of copies
    // and enough garbage to keep two collectors busy (the Lua side made a
    // 5.2 MB string per push as well).
    //
    // Now there is ONE persistent direct ByteBuffer. The LOVE thread memcpys
    // straight from LOVE's ImageData into it (dsbridge holds the address),
    // and the UI thread copies it into the Bitmap. Two copies total, no
    // steady-state allocation. The buffer OBJECT is the monitor both sides
    // take -- dsbridge via JNI MonitorEnter, the view via synchronized -- so
    // a blit can never read a half-written frame.
    // ------------------------------------------------------------------

    // ------------------------------------------------------------------
    // Zero-readback GPU SurfaceView handoff (OpenGL ES 3.0 EGLWindowSurface).
    //
    // CompanionProbeView is a SurfaceView; its Surface is exposed to dsbridge
    // along with a 20-byte direct control block [seq, w, h, valid, thermal] so
    // steady-state frames check surface validity and device thermal headroom in
    // native memory with zero JNI calls.
    // ------------------------------------------------------------------

    private static final ByteBuffer SURFACE_CTRL =
            ByteBuffer.allocateDirect(20).order(ByteOrder.nativeOrder());
    private static Surface companionSurface;
    private static int companionSurfaceSeq = 0;

    public static void setCompanionSurface(Surface surface, int w, int h) {
        synchronized (SURFACE_CTRL) {
            companionSurface = (surface != null && surface.isValid() && w > 0 && h > 0)
                    ? surface : null;
            companionSurfaceSeq++;
            SURFACE_CTRL.putInt(0, companionSurfaceSeq);
            SURFACE_CTRL.putInt(4, companionSurface != null ? w : 0);
            SURFACE_CTRL.putInt(8, companionSurface != null ? h : 0);
            SURFACE_CTRL.putInt(12, companionSurface != null ? 1 : 0);
            Log.i(TAG, "companion surface seq=" + companionSurfaceSeq
                    + " valid=" + (companionSurface != null)
                    + " size=" + w + "x" + h);
        }
    }

    @Keep
    public static ByteBuffer getCompanionSurfaceCtrlFromNative() {
        return SURFACE_CTRL;
    }

    @Keep
    public static Surface getCompanionSurfaceFromNative() {
        synchronized (SURFACE_CTRL) {
            return (companionSurface != null && companionSurface.isValid())
                    ? companionSurface : null;
        }
    }

    private static ByteBuffer sharedFrame;

    /** LOVE thread. (Re)allocate the shared buffer; dsbridge caches it. */
    @Keep
    public static ByteBuffer acquireFrameBufferFromNative(int w, int h) {
        ByteBuffer buf = ByteBuffer.allocateDirect(w * h * 4);
        sharedFrame = buf;
        Log.i(TAG, "shared frame buffer " + w + "x" + h
                + " (" + (w * h * 4 / 1024) + " KiB, direct)");
        return buf;
    }

    /** LOVE thread, after it filled the shared buffer. */
    @Keep
    public static void frameReadyFromNative(final int w, final int h) {
        final BalatroActivity self = instance;
        final ByteBuffer buf = sharedFrame;
        if (self == null || buf == null || w <= 0 || h <= 0) {
            return;
        }
        UI.post(new Runnable() {
            @Override public void run() {
                if (self.companion != null) {
                    self.companion.updateFrame(buf, w, h);
                }
            }
        });
    }

    /**
     * Lua -> Java, raw RGBA8 frame -- the byte[] FALLBACK path, kept for a
     * build whose native module predates the shared buffer. Costs three more
     * copies and 5.2 MB of garbage per push than the path above.
     */
    @Keep
    public static void pushFrameFromNative(final byte[] pixels, final int w, final int h) {
        final BalatroActivity self = instance;
        if (self == null || pixels == null || w <= 0 || h <= 0) {
            return;
        }
        UI.post(new Runnable() {
            @Override public void run() {
                if (self.companion != null) {
                    self.companion.updateFrame(pixels, w, h);
                }
            }
        });
    }

    /**
     * The companion content view's size, as "WxH", or null if none is up.
     *
     * Lua must size its canvas from this and never from Display.getMode(),
     * which reports the native PORTRAIT panel. Note this is the
     * view size (1240x1025 on the Thor), not the display size (1240x1080) --
     * the system bar takes the difference.
     */
    @Keep
    public static String getCompanionSizeFromNative() {
        final BalatroActivity self = instance;
        if (self == null || self.companion == null) {
            return null;
        }
        return self.companion.contentSize();
    }

    /** Double-tap on screen 2 hides/restores it. UI thread. */
    public static void toggleCompanionHidden() {
        final BalatroActivity self = instance;
        if (self != null && self.companion != null) {
            self.companion.toggleUserHidden();
        }
    }

    /** Called from the UI thread when screen 2 is touched. */
    public static void postEvent(String event) {
        EVENTS.offer(event);
    }
}
