#!/usr/bin/env python3
"""Bind a pinned local UI source tree to the optional Android test APK, never the main APK."""

import argparse
from hashlib import sha256
from pathlib import Path


def checked(path, expected):
    data = path.read_bytes()
    if sha256(data).hexdigest() != expected:
        raise ValueError(f"Unexpected reference revision for {path.name}")
    return data.decode()


def section(source, start, end):
    return source[source.index(start):source.index(end, source.index(start) + len(start))]


def generate(ui, output, resources):
    output.mkdir(exist_ok=True, parents=True)
    package = "package dev.ondori.digues.reference;"
    popup = checked(ui.parents[3] / "res/anim/popup_context_in.xml",
                    "7544aacf79d3e4d0a11541bf956ff333e238d7119a43165cabc9adfe898e890e")
    (resources / "anim").mkdir(exist_ok=True, parents=True)
    (resources / "anim/reference_popup.xml").write_text(popup)
    clock = checked(ui / "Components/MsgClockDrawable.java",
                    "de9eb4f672f25a5d5ea62e5e69fc3edd08ccd38e700fcb00d8b73e98708e8132")
    clock = clock.split(";", 1)[1].replace("import org.telegram.messenger.AndroidUtilities;", "")
    clock = clock.replace("System.currentTimeMillis()", "AndroidUtilities.time")
    (output / "MsgClockDrawable.java").write_text(package + clock + """
final class AndroidUtilities {
    static float density;
    static long time;
    static float dpf2(float v) { return density * v; }
    static int dp(float v) { return (int) Math.ceil(v * density); }
}
""")
    chat_cell = checked(ui / "Cells/ChatMessageCell.java",
                        "6ae9da45317e2d000d0c2f1d18dfdeaa8bdec12089f378b12067c4f102ba2c49")
    dialog_cell = checked(ui / "Cells/DialogCell.java",
                          "8cadeaf16a503009765b8e673f4d54b6fc34e90b3aec61b274bc0bf88b5fda0c")
    status = section(chat_cell, "    private void drawStatusDrawable(", "    Paint srcOutPaint")
    preamble = section(status, "        final boolean useScale", "        float timeY;")
    bubble = section(status, "        if (drawCheck2) {", "        if (drawError) {")
    checks = section(dialog_cell, "    private void drawCheckStatus(", "    public boolean isPointInsideAvatar")
    (output / "ReferenceStatus.java").write_text(package + """
import android.graphics.*;
import android.graphics.drawable.Drawable;

public final class ReferenceStatus {
    private final MsgClockDrawable clock;
    private final boolean pinnedBottom = false, pinnedTop = false, drawSelectionBackground = false, bigRadius = true;
    private final float offsetX = 0, timeYOffset = 0, timeAlpha = 1;
    private final ReferenceStatus currentMessageObject = this;
    private final ReferenceStatus Theme = this;
    private final int key_drawable_msgOutCheckReadSelected = 0, key_drawable_msgOutCheckRead = 0;
    private final int key_drawable_msgOutCheckSelected = 0, key_drawable_msgOutCheck = 0;
    private final int key_drawable_msgOutHalfCheckSelected = 1, key_drawable_msgOutHalfCheck = 1;
    private final int key_drawable_msgStickerCheck = 0, key_drawable_msgStickerHalfCheck = 1;
    private final Drawable chat_msgMediaCheckDrawable, chat_msgMediaHalfCheckDrawable;
    private final Drawable dialogs_checkReadDrawable, dialogs_checkDrawable, dialogs_halfCheckDrawable, dialogs_clockDrawable;
    private final int halfCheckDrawLeft, checkDrawLeft, checkDrawLeft1, checkDrawTop;
    private final int clockDrawLeft = 0;
    private final float layoutWidth, layoutHeight, timeY;
    private final boolean media;
    public ReferenceStatus(float density, int width, int height, int color, Drawable full, Drawable half, boolean onMedia) {
        AndroidUtilities.density = density;
        AndroidUtilities.time = 0;
        clock = new MsgClockDrawable();
        clock.setColor(color);
        dialogs_clockDrawable = clock;
        full.setColorFilter(new PorterDuffColorFilter(color, PorterDuff.Mode.SRC_IN));
        half.setColorFilter(new PorterDuffColorFilter(color, PorterDuff.Mode.SRC_IN));
        dialogs_checkReadDrawable = dialogs_checkDrawable = chat_msgMediaCheckDrawable = full;
        dialogs_halfCheckDrawable = chat_msgMediaHalfCheckDrawable = half;
        halfCheckDrawLeft = checkDrawLeft1 = width - full.getIntrinsicWidth();
        checkDrawLeft = halfCheckDrawLeft - dp(5.5f);
        checkDrawTop = (height - full.getIntrinsicHeight()) / 2;
        media = onMedia;
        layoutWidth = width + dp(onMedia ? 23.5f : 18);
        timeY = checkDrawTop + full.getIntrinsicHeight();
        layoutHeight = timeY + dp(8);
    }
    private int dp(float v) { return AndroidUtilities.dp(v); }
    private void invalidate() {}
    private boolean shouldDrawTimeOnMedia() { return media; }
    private boolean shouldDrawWithoutBackground() { return false; }
    private Drawable getThemedDrawable(int key) { return key == 1 ? chat_msgMediaHalfCheckDrawable : chat_msgMediaCheckDrawable; }
    private void setDrawableBounds(Drawable d, float x, float y) {
        d.setBounds((int) x, (int) y, (int) x + d.getIntrinsicWidth(), (int) y + d.getIntrinsicHeight());
    }
    public void drawClock(Canvas canvas, int elapsed) {
        AndroidUtilities.time = elapsed;
        setDrawableBounds(clock, 0, 0);
        clock.draw(canvas);
    }
    public void drawList(Canvas canvas, boolean two, boolean moving, float progress) {
        drawCheckStatus(canvas, false, two, true, moving, progress);
    }
    public void drawBubble(Canvas canvas, boolean drawCheck1, boolean moveCheck, float progress) {
        boolean drawCheck2 = true;
        float alpha = 1f;
""" + preamble + bubble + """
    }
""" + checks + """
}
""")
    composer = checked(ui / "Components/ChatActivityEnterView.java",
                       "3ce23c3da2d47c2d2d7b92b0ca29b79b3e52cc5246b62c3f3268a9bbf60af8b4")
    show = section(composer, "animators.add(animateSendButton(true));", "runningAnimation.addListener(")
    hide = section(composer, "animators.add(ObjectAnimator.ofFloat(audioVideoSendButton, View.ALPHA, alpha));",
                   "runningAnimation.addListener(")
    sending = composer[:composer.index("animators.add(animateSendButton(true));")].rsplit("runningAnimation = new AnimatorSet();", 1)[1]
    shrink = section(sending, "animators.add(ObjectAnimator.ofFloat(audioVideoSendButton, View.SCALE_X, 0.1f));", "}")
    expand = section(composer, "animators.add(ObjectAnimator.ofFloat(audioVideoSendButton, View.SCALE_X, 1f));", "if (cancelBotButton")
    (output / "ReferenceComposer.java").write_text(package + """
import android.animation.*;
import android.view.View;
import java.util.ArrayList;
public final class ReferenceComposer {
    public static AnimatorSet swap(View audioVideoSendButton, boolean toRecord) {
        AnimatorSet runningAnimation = new AnimatorSet();
        ArrayList<Animator> animators = new ArrayList<>();
        if (toRecord) {
            float alpha = 1f;
""" + expand + hide[hide.index("runningAnimation.playTogether"):] + """
        } else {
""" + shrink + show[show.index("runningAnimation.playTogether"):] + """
        }
        return runningAnimation;
    }
}
""")
    columns = checked(ui / "Components/TableColumnBalancer.java",
                      "0ad9797fed6f2a796a3009f8208cb40123600daf5bfe9e1f09cca88aacc75201")
    (output / "TableColumnBalancer.java").write_text(package + columns.split(";", 1)[1])
    overlay = checked(ui / "ActionBar/SimpleActionBarMenuOverlay.java",
                      "3c3c6aeff3892b480f3a877cab85851b283e55de369a9b4f6d1f85e68b398f0d")
    spring = section(overlay, "    private static double springStep", "    private void startAnimation")
    smooth = section(overlay, "    private static float smooth", "    /* Layout */")
    shape = section(overlay, "            menuW = t > 0.7f", "            // the button settles")
    fade = section(overlay, "        final float ca = pillBelow", "        if (ca > ")
    (output / "ReferenceTitleMenu.java").write_text(package + """
public final class ReferenceTitleMenu {
    private static class Utilities {
        static float clamp01(float x) { return Math.min(1f, Math.max(0, x)); }
    }
    private static void setAnimating(boolean animating) {}
""" + spring + smooth + """
    public static float[] frame(float t, boolean opened, float f) {
        float menuW, menuH;
        if (opened) {
""" + shape + """
        }
        float m = Utilities.clamp01(Math.max(menuW, menuH)), cm = m;
        boolean pillBelow = false, textPill = false;
""" + fade + """
        return new float[] {menuW, menuH, ca};
    }
}
""")
    reactions = checked(ui / "Components/ReactionsContainerLayout.java",
                        "aca022f79a6591deadddef9c54c7bc793689fd9a81d27936d2df85dfda10ed57")
    clip = section(reactions, "    private final static float CLIP_PROGRESS", ";") + ";"
    edges = section(reactions, "        float lt = 0, rt = 1;", "        float pullingLeftOffsetProgress")
    edges = edges.replace("LocaleController.isRTL || mirrorX", "false")
    pointer = section(reactions, "        float cPr = (Math.max(CLIP_PROGRESS", "        float br =")
    delay = section(reactions, "                    delay = (int) (200 *", ";").strip().replace(
        "recyclerListView.getMeasuredWidth()", "count")
    icon = section(reactions, "                    enterAnimator.setDuration(150);", "                    enterAnimator.start();")
    more = section(reactions, "                valueAnimator.setStartDelay((long) (delay * durationScale));",
                   "                valueAnimator.start();")
    (output / "ReferenceReactions.java").write_text(package + """
import android.animation.ValueAnimator;
import android.view.animation.OvershootInterpolator;

public final class ReferenceReactions {
""" + clip + """
    public static float left(float transitionProgress) {
""" + edges + """
        return lt;
    }
    public static float pointer(float transitionProgress) {
""" + pointer + """
        return cPr;
    }
    public static ValueAnimator item(int index, int count) {
        float childCenterX = index + .5f;
        float durationScale = 1f;
        int """ + delay + """;
        if (index == count - 1) {
            ValueAnimator valueAnimator = ValueAnimator.ofFloat(0, 1);
            valueAnimator.setInterpolator(new OvershootInterpolator());
""" + more + """
            return valueAnimator;
        }
        ValueAnimator enterAnimator = ValueAnimator.ofFloat(0, 1);
""" + icon + """
        return enterAnimator;
    }
}
""")
    bezier = checked(ui / "Components/CubicBezierInterpolator.java",
                     "747f7b8f511249f14bc1b567088d7e0da3639729263a6f56243eb61c2ba19387")
    (output / "CubicBezierInterpolator.java").write_text(package + bezier.split(";", 1)[1])
    blur = checked(ui / "Components/blur3/DownscaleScrollableNoiseSuppressor.java",
                   "2f6fbeac7af65d251f6db7b6d62aa1197477c6739aeac48b8cb5770e143844e6")
    sigma = section(blur, "    public static final float BLUR_SIGMA_SCALE", "    public static final float MAX_RADIUS")
    (output / "ReferenceBlur.java").write_text(package + "\npublic final class ReferenceBlur {\n" + sigma + "}\n")
    folders = checked(ui / "Components/FilterTabsView.java",
                      "4e4846dc7dc122d5cea1c3273253a6d30039e58ec828ec656dfc0d706f32b73a")
    dialogs = checked(ui / "DialogsActivity.java",
                      "1822f6d9b2f1eed0b45a47d750cfa6dfc58c3faf08e15dc145e9c8b579b0de66")
    utils = checked(ui.parent / "messenger/AndroidUtilities.java",
                    "06f2ac6c8b89f9c6a67f13013e496efbb683784cfd57420ed1b090a6aec13047")
    dp = section(utils, "    public static int dp(float value) {", "\n    }") + "\n    }\n"
    scanner = checked(ui / "CameraScanActivity.java",
                      "b5651e6981c598829ff9f171217a69f7530e560c8e0ef5535267d046cac1f5d5")
    frame = section(scanner, "                    RectF bounds = getBounds();", "\n                }\n                return result;")
    circle = section(scanner, "            private RectF aroundPoint(", "\n        };")
    size = section(scanner, "    private void updateNormalBounds()", "\n    private RectF getBounds()")
    lerp = section(utils, "    public static int lerp(int a, int b, float f)", "\n    }") + "\n    }\n"
    (output / "ReferenceScan.java").write_text(package + """
import android.graphics.*;

public final class ReferenceScan {
    private static float density;
    static final class AndroidUtilities {
        static final RectF rectTmp = new RectF();
""" + lerp + """
    }
    private final Paint paint = new Paint();
    private final Paint cornerPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Path path = new Path();
    private final ReferenceScan child = this, fragmentView = this;
    private RectF normalBounds;
    private float backShadowAlpha;
    private int width, height;

    int getWidth() { return width; }
    int getHeight() { return height; }
    int getMeasuredWidth() { return width; }
    int getMeasuredHeight() { return height; }
    private RectF getBounds() { return normalBounds; }
""" + dp + size + circle + """
    public void draw(Canvas canvas, float dpi, float qrAppearingValue) {
        width = canvas.getWidth();
        height = canvas.getHeight();
        density = dpi;
        backShadowAlpha = .5f;
        paint.setColor(0x7f000000);
        cornerPaint.setColor(0xffffffff);
        cornerPaint.setStyle(Paint.Style.FILL);
        updateNormalBounds();
""" + frame + """
    }
}
""")
    snap = section(utils, "    public static float distanceInfluenceForSnapDuration(",
                   "    public static void makeAccessibilityAnnouncement(")
    duration = section(dialogs, "                        int width = getMeasuredWidth();\n                        int halfWidth = width / 2;",
                       "                        tabsAnimation.setDuration(duration);")
    ease = section(dialogs, "    private static final Interpolator interpolator = t ->", "    private Bulletin topBulletin;")
    tab_metrics = section(folders, "    private static final float TAB_PADDING_WIDTH = ", "    private static final float TAB_COUNTER_HEIGHT = ")
    tab_metrics += section(folders, "    private static final float TAB_COUNTER_HEIGHT = ", "\n")
    counter = section(folders, "            final int counterResultWidth;", "        public boolean setTitle(")
    (output / "ReferenceFolders.java").write_text(package + """
import android.view.animation.Interpolator;
public final class ReferenceFolders {
    private static float density;
    private static final boolean isEditing = false, isDefault = false;
    private final TextWidth textCounterPaint = new TextWidth();
    private static final class TextWidth {
        int value;
        float measureText(String text) { return value; }
    }
    private int pageWidth;
    private int getMeasuredWidth() { return pageWidth; }
    private static final class AndroidUtilities {
""" + snap + """
    }
""" + dp + ease + tab_metrics + """
    public float ease(float t) { return interpolator.getInterpolation(t); }
    public int duration(int page, float dx, float velX) {
        this.pageWidth = page;
""" + duration + """
        return duration;
    }
    public int width(int title, int badge, float scale) {
        density = scale;
        textCounterPaint.value = badge;
        return content(title, badge) + dp(TAB_PADDING_WIDTH);
    }
    private int content(int width, int c) {
""" + counter + """
}
""")
    enter = checked(ui / "TextMessageEnterTransition.java",
                    "0f9f4dd2a3d2d10c9483613410c9783c818915e6fdabc272995e30de8ae48171")
    animator = checked(ui / "recyclerview/ChatListItemAnimator.java",
                       "50b07f145e5eecd56097576bc92779b207be08f992e5eb6fc79ea3b0d0da732a")
    constants = section(animator, "    public static final long DEFAULT_DURATION", "\n\n")
    timing = section(enter, "        float progress = ChatListItemAnimator.", "        float outA")
    movement = section(enter, "        float p2 = CubicBezierInterpolator.", "        float toX =")
    scaling = section(enter, "        float scale = progressX", "        float scale2;")
    (output / "ReferenceArrival.java").write_text(package + """
import android.view.animation.Interpolator;
public final class ReferenceArrival {
    public static final class ChatListItemAnimator {
""" + constants + """
    }
    private float progress;
    public float[] sample(float t, float scaleFrom) {
        this.progress = t;
""" + timing + movement + scaling + """
        return new float[] { progress, progressX, alphaProgress, scale };
    }
}
""")

    message = checked(ui / "ActionBar/MessageDrawable.java",
                      "292dc0a6082cdd4435650eea225c97fd171f3c71d55c81d2855a1a787062aa2e")
    contour = section(message, "    private void generatePath(", "    public void setDrawFullBubble")
    (output / "ReferenceBubble.java").write_text(package + """
import android.graphics.*;

public final class ReferenceBubble {
    private static final int TYPE_PREVIEW = 1, TYPE_MEDIA = 2;
    private final RectF rect = new RectF();
    private boolean drawFullBubble = true, botButtonsBottom = false;
    private boolean isOut, isTopNear, isBottomNear;
    private float density;
    private int topY, currentBackgroundHeight, currentType;

    public Path render(int width, int height, float scale, float radius, boolean mine,
            boolean above, boolean below, boolean media) {
        isOut = mine;
        isTopNear = above;
        isBottomNear = below;
        currentType = below || media ? TYPE_MEDIA : 0;
        density = scale;
        int pad = dp(2);
        int narrow = currentType == TYPE_MEDIA ? dp(6) : 0;
        Rect bounds = new Rect(-pad + (mine ? 0 : narrow), -pad,
            width + pad - (mine ? narrow : 0), height + pad);
        Path path = new Path();
        generatePath(path, bounds, pad, dp(radius), dp(6), dp(Math.min(6, radius)), 0, true, true, true);
        return path;
    }
    private int dp(float v) { return (int) Math.ceil(v * density); }

""" + contour + "}\n")

    wave = checked(ui / "Components/SeekBarWaveform.java",
                   "7506e6e5a099eac2fdcc3ef3bd52ff9507b30cf073c423aef91f39d3aae62458")
    heights = section(wave, "    private float[] calculateHeights(", "    private boolean exploding")
    add_bar = section(wave, "    private void addBar(", "    public void setWaveScaling")
    bars = section(wave, "            for (int barNum = 0; barNum < totalBarsCount; barNum++) {",
                   "\n        }\n\n        if (exploding")
    (output / "ReferenceWave.java").write_text(package + """
import android.graphics.*;
import androidx.core.math.MathUtils;

public final class ReferenceWave {
    private int height;
    private float waveScaling = 1f;
    private byte[] waveformBytes;
    private static class AndroidUtilities {
        static float density;
        static RectF rectTmp = new RectF();
        static float dpf2(float v) { return density * v; }
    }
    private int dp(float v) { return (int) Math.ceil(v * AndroidUtilities.density); }

    public Path render(byte[] data, int width, int height, float scale, float appearProgress) {
        this.height = height;
        this.waveformBytes = data;
        AndroidUtilities.density = scale;
        boolean reverse = false;
        float totalBarsCount = width / AndroidUtilities.dpf2(3);
        float[] heights = calculateHeights((int) totalBarsCount);
        Path path = new Path();
""" + bars + """
        return path;
    }
""" + heights + add_bar + "}\n")

    viewer = checked(ui / "PhotoViewer.java",
                     "09c9ff6fa0928305d055eb03c88a70cc7120c5fb84944707322d09f903dba203")
    pinch = section(viewer, "                translationX = (pinchCenterX - getContainerViewWidth() / 2) - "
                    "((pinchCenterX - getContainerViewWidth() / 2) - pinchStartX) * (scale / pinchStartScale);",
                    "                updateMinMax(scale);")
    (output / "ReferencePinch.java").write_text(package + """
public final class ReferencePinch {
    private final int width, height;
    public ReferencePinch(int w, int h) { width = w; height = h; }
    private int getContainerViewWidth() { return width; }
    private int getContainerViewHeight() { return height; }
    public float[] translation(float pinchCenterX, float pinchCenterY, float pinchStartX, float pinchStartY,
                               float scale, float pinchStartScale) {
        float translationX, translationY;
""" + pinch + """
        return new float[] { translationX, translationY };
    }
}
""")

    track = checked(ui / "Components/VideoPlayerSeekBar.java",
                    "3208dca24f3eaf40f8b309d96152a5dbbcea6eb658cd2faa4c2d7ee8bf9f1467")
    touch = section(track, "    public boolean onTouch(int action, float x, float y)", "    public void setColors(")
    (output / "ReferenceTrack.java").write_text(track[:track.index("package ")] + package + """
import android.view.MotionEvent;
public final class ReferenceTrack {
    private int thumbWidth, width, height, thumbX, thumbDX;
    private float transitionProgress, animatedThumbX;
    private boolean pressed, pressedDelayed;
    private final int padding;
    public int draggingThumbX;
    public final int range;
    private interface Listener {
        void onSeekBarDrag(float at);
        void onSeekBarContinuousDrag(float at);
    }
    private Listener delegate;
    private static class AndroidUtilities {
        static void runOnUIThread(Runnable task, int millis) { task.run(); }
    }
    public ReferenceTrack(int w, int h, float density, float progress) {
        padding = (int) Math.ceil(2 * density);
        thumbWidth = (int) Math.ceil(24 * density);
        height = h;
        width = w - 2 * padding;
        range = width - thumbWidth;
""" + section(track, "        int newThumb = (int) Math.ceil(", "        if (animated)") + """
        thumbX = newThumb;
    }
    public float read(int action, float x) {
        if (!onTouch(action, x - padding, height / 2f)) throw new IllegalStateException();
        return draggingThumbX / (float) range;
    }
""" + touch + "}\n")

    skip = checked(ui / "Components/VideoForwardDrawable.java",
                   "7e7ca3a0dd76ff6f44fde841480f4a3dee784ddb3abd1a28167412964f30a2fc")
    skip = skip.split(";", 1)[1].split("import org.telegram.messenger.", 1)[0] + skip[skip.index(
        "public class VideoForwardDrawable"):]
    (output / "VideoForwardDrawable.java").write_text(package + skip[:skip.rfind("}")] + """
    private static final class AndroidUtilities {
        static float density;
        static android.graphics.RectF rectTmp = new android.graphics.RectF();
        static int dp(float n) { return (int) Math.ceil(n * density); }
    }
    private static final class LocaleController {
        static String formatPluralString(String unit, int count) { return count + " seconds"; }
    }
    public static VideoForwardDrawable create(float density) {
        AndroidUtilities.density = density;
        return new VideoForwardDrawable(false);
    }
    public void render(Canvas canvas, boolean left, float at) {
        setOneShootAnimation(true);
        leftSide = left;
        setTime(10000);
        animating = false;
        animationProgress = at;
        draw(canvas);
    }
}
""")

    clipping = checked(ui / "Components/ClippingImageView.java",
                       "3e58821637176fee1629f9efc0c68c1da14ea22bb2cbdf78c0754ee48ac23eac")
    # Keep the original Android draw path and shader transforms. Binding a Bitmap directly
    # only removes the reference app's lifetime and logging dependencies.
    transform = section(utils, "    public static void setRectToRect(Matrix matrix, RectF src, RectF dst,",
                        "    public static Vibrator getVibrator()")
    view = clipping[clipping.index("public class ClippingImageView extends View"):].replace(
        "ClippingImageView", "ReferenceClipping").replace("FileLog.e(e);", "throw new AssertionError(e);")
    holder = """
    private static final class AndroidUtilities {
    """ + transform + """
    }
    private static final class ImageReceiver {
        static final class BitmapHolder {
            final Bitmap bitmap;
            BitmapHolder(Bitmap value) { bitmap = value; }
            int getWidth() { return bitmap.getWidth(); }
            int getHeight() { return bitmap.getHeight(); }
            boolean isRecycled() { return bitmap.isRecycled(); }
            void release() { }
        }
    }
    public void bind(Bitmap image) { setImageBitmap(new ImageReceiver.BitmapHolder(image)); }
"""
    (output / "ReferenceClipping.java").write_text(clipping[:clipping.index("package ")] + package + """
import android.content.Context;
import android.graphics.*;
import android.view.View;
import androidx.annotation.Keep;
import java.util.Arrays;

""" + view[:view.rindex("}")] + holder + "}\n")
    sample = Path(__file__).resolve().parents[2] / "scripts/test-peer/fixtures/photo.jpg"
    (resources / "raw").mkdir(exist_ok=True, parents=True)
    (resources / "raw/reference_photo.jpg").write_bytes(sample.read_bytes())

    gallery_reference(ui, output, package, dp, utils)
    reaction_reference(ui, output, package)
    crop_reference(ui, output, package)
    wallpaper_reference(ui, output, package)
    voice_reference(ui, output, package)


def voice_reference(ui, output, package):
    animator = checked(ui / "Components/PathAnimator.java",
                       "4dccacab9d7aa3894ae90fa015d68c54c02cfec978f7b2b02f1e0c62987683af")
    control = checked(ui / "Components/PlayPauseDrawable.java",
                      "c48fe05b11dcb18cbe54006d81352cade79c80c9cf57b628a9e301fea5dee0ab")
    theme = checked(ui / "ActionBar/Theme.java",
                    "93e1ce1849d50cef24ab4b2c53a08c31b947917a21b5ffe729aae45e682a1893")
    animator = animator.replace("package org.telegram.ui.Components;", package)
    animator = animator.replace("import org.telegram.messenger.AndroidUtilities;", "")
    animator = animator.replace("import org.telegram.messenger.FileLog;", "").replace("FileLog.e(e);", "throw new AssertionError(e);")
    (output / "PathAnimator.java").write_text(animator)
    keyframes = section(theme, "            playPauseAnimator = new PathAnimator(", "\n\n")
    rotation = section(control, "        canvas.translate(bounds.centerX()", "        canvas.restore();")
    (output / "ReferencePlay.java").write_text(package + """
import android.graphics.*;

public final class ReferencePlay {
    private static class Theme {
        static PathAnimator playPauseAnimator;
        static void resetForDisplay() {
""" + keyframes + """
        }
    }

    public ReferencePlay(float density) {
        AndroidUtilities.density = density;
        Theme.resetForDisplay();
    }

    public void draw(Canvas canvas, float progress) {
        final int size = AndroidUtilities.dp(12);
        Rect bounds = new Rect(0, -size / 2, size, size / 2);
        Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        paint.setColor(Color.WHITE);
        canvas.save();
""" + rotation + """
        canvas.restore();
    }
}
""")
    voice = checked(ui / "Components/RecordedAudioPlayerView.java",
                    "82477fd4568bb3f643eee8d3d27605ce496fd3618ad16fe6f81af7a056a37cff")
    dust = checked(ui / "Components/Stardust.java",
                   "168971baa8c48c8bf274ed1926fedf2e35163f3e51365dcfa5fd2c708c58404a")
    dust = dust.split(";", 1)[1].replace("import org.telegram.messenger.AndroidUtilities;", "")
    (output / "Stardust.java").write_text(package + dust.replace("SystemClock.uptimeMillis()", "AndroidUtilities.time"))
    fields = section(voice, "    private static final int HANDLE_W", "    private boolean isDarkTheme()")
    methods = section(voice, "    private final int[] dustBucketN", "    private void drawInNew(")
    bounds = section(voice, "        final float capH = Math.min(", "        final long now = android.os.SystemClock.")
    wave = section(voice, "        final int count = Math.max(12,", "        final float played = currentProgressFraction()")
    paint = section(voice, "        boolean animating = false, anyCut = false;", "        final float fit = chipFitT.set(")
    (output / "ReferenceVoice.java").write_text(package + """
import android.graphics.*;

public final class ReferenceVoice {
    private static int dp(float v) { return AndroidUtilities.dp(v); }
    private static float clamp(float x, float hi, float lo) { return Math.min(hi, Math.max(x, lo)); }
    private static float clamp01(float x) { return clamp(x, 1, 0); }
    private static float ilerp(int x, int a, int b) { return (float)(x - a) / (b - a); }
    private static float lerp(float a, float b, float t) { return a + t * (b - a); }
    private static final class Theme {
        static int multAlpha(int c, float a) {
            return androidx.core.graphics.ColorUtils.setAlphaComponent(c, Math.max(0, Math.min(255, (int) (Color.alpha(c)*a))));
        }
    }
    private boolean isDarkTheme() { return dark; }
    private byte[] waveformData;
    private final float newContentAlpha = 1f;
    private final RectF capRect = new RectF(), tmpRect = new RectF();
    private final Paint capPaint = new Paint(Paint.ANTI_ALIAS_FLAG), barPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final float[] handleRadii = new float[8];
    private final Path handlePath = new Path();
    private float waveA, waveB, selLeftX, selRightX, trimWindowCenterX, trimWindowTop, left, right;
    private boolean dark;
    private int accent;

    public static ReferenceVoice make(float density, int tint, boolean night, byte[] data) {
        AndroidUtilities.density = density;
        AndroidUtilities.time = 100000L;
        ReferenceVoice result = new ReferenceVoice();
        result.accent = tint;
        result.dark = night;
        result.waveformData = data;
        return result;
    }
""" + fields + methods + """
    public void draw(Canvas canvas, RectF rect, float start, float end, float played, float playedVisible,
                     int activeHandle, float handlePress, float dt) {
        this.left = start;
        this.right = end;
        AndroidUtilities.time += (long)dt;
        boolean trimming = activeHandle >= 0;
        float progress = 1f;
        final int handleColor = handleColorFor(accent);
        final int barColor = androidx.core.graphics.ColorUtils.blendARGB(accent, 0xFFFFFFFF, 0.46f);
""" + bounds + wave + paint + "    }\n}\n")


def wallpaper_reference(ui, output, package):
    fade = checked(ui / "Components/blur3/BlurredBackgroundWithFadeDrawable.java",
                   "571081eef048f6ede5ef99b33483aba204df804005ef1b5ebd0022414795acdf")
    source = checked(ui.parent / "utils/glass/source/GlassSourceBitmap.java",
                     "a787fd3ede5e94e785b90e9d0a103fbb014429dbaedca8c710bbfce321586243")
    matrix = source[source.index("    private static void buildCenterCropMatrix("):source.rindex("}")]
    gradient = section(fade, "    private static LinearGradient createGradient(", "    public static void fillAlphaGradientColors")
    setup = section(fade, "        matrix.reset();", "\n    }")
    color_draw = section(fade, "            if (colorStaticLast != color ||gradientShader", "            return;")
    image_draw = section(fade, "            final int color = Color.BLACK;", "            return;")
    fields = section(fade, "    private final Matrix matrix =", "    private int fadeHeight;")
    (output / "ReferenceFade.java").write_text(package + """
import android.graphics.*;
import android.os.Build;
import androidx.core.graphics.ColorUtils;

public final class ReferenceFade {
    private final int alpha = 255;
    private final boolean opacity = true;
    private final Paint colorStaticPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private int colorStaticLast;
    private final Matrix centerCrop = new Matrix();
    private final ReferenceFade drawable = this;
    private final ReferenceFade s = this;
    private Matrix getMatrix() { return centerCrop; }
    private int getSourceOffsetX() { return 0; }
    private int getSourceOffsetY() { return 0; }
""" + fields + matrix + gradient + """
    public void draw(Canvas canvas, Rect bounds, int shade, Bitmap bitmap, int fadeHeight) {
        shader = createGradient(Color.BLACK, opacity);
""" + setup + """
        if (bitmap == null) {
            final int color = shade;
""" + color_draw + """
        } else {
            buildCenterCropMatrix(centerCrop, bitmap.getWidth(), bitmap.getHeight(), canvas.getWidth(), canvas.getHeight(), 0);
""" + image_draw + """
        }
    }
}
""")


def crop_reference(ui, output, package):
    crop = checked(ui / "Components/Crop/CropAreaView.java",
                   "915cca8ea850204416603bb2b75264ef8c2741b0ec93c751d9ee15e7c8db5d5d")
    init = section(crop, "        dimPaint = new Paint();", "        eraserPaint =")
    draw = section(crop, "            int lineThickness = AndroidUtilities.dp(2 / scale);",
                   "\n        } else {\n            float width = getMeasuredWidth()")
    (output / "ReferenceCrop.java").write_text(package + """
import android.graphics.*;

public final class ReferenceCrop {
    private final Paint dimPaint, framePaint, shadowPaint, linePaint, handlePaint;
    private enum GridType { NONE, MINOR, MAJOR }
    private final GridType gridType = GridType.MAJOR, previousGridType = GridType.NONE;
    private final float scale = 1f, tx = 0f, ty = 0f, rotate = 0f, frameAlpha = 1f;
    private final float overrideDimAlpha = -1f, overrideFrameAlpha = -1f;
    private final boolean dimVisibile = true, frameVisible = true;
    private final int viewWidth, viewHeight;
    private int getWidth() { return viewWidth; }
    private int getHeight() { return viewHeight; }
    public ReferenceCrop(int w, int h, float density) {
        viewWidth = w;
        viewHeight = h;
        AndroidUtilities.density = density;
""" + init + """
    }
    public void draw(Canvas canvas, RectF actualRect, float gridProgress) {
""" + draw + """
    }
}
""")


def reaction_reference(ui, output, package):
    chips = checked(ui / "Components/Reactions/ReactionsLayoutInBubble.java",
                    "1206eb1a175cc50ca5dad6d25378f6c404325038483b54e30dcd19f19d965827")
    start = section(chips, "        int maxWidth = 0;\n        int currentX = 0;", "            if (button.isSmall) {")
    measure = section(chips, "                button.width = (int) (dp(8) + dp(20)", "\n            }\n\n            if (currentX +")
    wrap = section(chips, "            if (currentX + button.width > availableWidth)", "\n        if (gravity == Gravity.RIGHT")
    height = section(chips, "        height = currentY + (reactionButtons", ";") + ";"
    move = section(chips, "            float x = reactionButton.x;", "            float alpha = 1f;")
    width = section(chips, "                w = (int) (width * progress + animateFromWidth", ";") + ";"
    show = section(chips, "                float s = 0.5f + 0.5f * animationProgress;", "                canvas.scale")
    hide = section(chips, "            float s = 0.5f + 0.5f * (1f - animationProgress);", "            canvas.save()")
    avatars = checked(ui / "Components/AvatarsDrawable.java",
                      "7db91691d0060031fb884f97e85c8334fdfab700db408b4e216f28cb41b50ad0")
    factor = section(avatars, "    private float overrideSizeStepFactor", ";") + ";"
    step = section(avatars, "            toAdd = (int) (overrideSize *", ";") + ";"
    position = section(avatars, "imageReceiver.setImageX((int) (toX * transitionProgress", ");")
    enter = section(avatars, "canvas.scale(transitionProgress, transitionProgress,", "imageReceiver.getCenterX()")
    leave = section(avatars, "canvas.scale(1f - transitionProgress, 1f - transitionProgress,", "imageReceiver.getCenterX()")
    (output / "ReferenceChips.java").write_text(package + """
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;

public final class ReferenceChips {
    private final float density;
    private int dp(int value) { return (int) Math.ceil(value * density); }
    private static final int ANIMATION_TYPE_MOVE = 3;
    private final List<Integer> reactionLineWidths = new ArrayList<>();
    public final ArrayList<ReactionButton> reactionButtons = new ArrayList<>();
    public int height;
    public static final class ReactionButton {
        public int x, y, width, height, top;
        float animateFromX, animateFromY;
        int animationType = ANIMATION_TYPE_MOVE;
        Object animatedEmojiDrawable;
        ReactionButton avatarsDrawable, counterDrawable = this;
        boolean hasName;
        ReactionButton textDrawable = this;
        List<Integer> users;
        int counter;
        int getCurrentWidth() { return counter; }
        int getAnimateToWidth() { return 0; }
    }

    public ReferenceChips(float density, int availableWidth, int[] avatars, int[] counters) {
        this.density = density;
        for (int i = 0; i < avatars.length; i++) {
            ReactionButton item = new ReactionButton();
            item.users = Collections.nCopies(avatars[i], 0);
            if (avatars[i] > 0) item.avatarsDrawable = item;
            item.counter = counters[i];
            reactionButtons.add(item);
        }
""" + start + measure + "\n" + wrap + "\n" + height + """
    }
    public static float[] move(ReactionButton previous, ReactionButton reactionButton, float animationProgress) {
        reactionButton.animateFromX = previous.x;
        reactionButton.animateFromY = previous.y;
        float progress = animationProgress;
        int width = reactionButton.width, animateFromWidth = previous.width, w;
""" + move + width + """
        return new float[] {x, y, w};
    }
    public static float[] scales(float animationProgress) {
        float alpha;
""" + show + """
        float entrance = s;
""" + hide.replace("float s =", "s =") + """
        return new float[] {entrance, alpha, s};
    }
""" + factor + """
    public float[] face(int from, int to, float transitionProgress) {
        int overrideSize = dp(20), toAdd;
""" + step + """
        int fromX = toAdd * from, toX = toAdd * to;
        return new float[] {
""" + position.split("setImageX(")[1] + ", " + enter.split("(")[1] + leave.split("(")[1] + """
        };
    }
}
""")


def gallery_reference(ui, output, package, dp, utils):
    alert = checked(ui / "Components/ChatAttachAlert.java",
                    "3e9bfe9106f4d42ab228fbd8414406ad7a6e9eb263a5514334349fd490864a29")
    tab = checked(ui / "Components/glass/GlassTabView.java",
                  "9ba585b879047df3e7d05d9d52ab196038231f7d094fa6b864a778c27f4d3425")
    cell = checked(ui / "Cells/PhotoAttachPhotoCell.java",
                   "a92c1d247c5ae8068e589206b9d92e888c161e769a353d7f62ecb18bc25fc7e6")
    box = checked(ui / "Components/CheckBoxBase.java",
                  "ad07ed5e2ea0f975a8126d66ca271e710b7da786e132424b29a91b4bcf98fbe6")
    appear = section(alert, "                float startTime = 32.0f * (3 - a);",
                     "                if (child instanceof AttachButtonBase)")
    appear = appear.replace("View child = buttonsRecyclerView.getChildAt(a);", "Probe child = new Probe();")
    measure = section(tab, "        final float textWidth = measureTextWidth();\n        final float padding = lerp", "\n    }")
    animator = section(cell, "                final ObjectAnimator scaleX =", "\n                // the grid fills")
    # Keep the original photo and chat selection drawing paths without the resource loader.
    tick = section(box, "                    path.reset();\n                    float scale = 1f;", "\n                }\n            }\n        }")
    offset_color = section(utils, "    public static int getOffsetColor(int color1, int color2, float offset, float alpha)",
                           "\n    public static int indexOfIgnoreCase")
    geometry = section(box, "        float rad = dp(size / 2);", "        final boolean cutCheck")
    rings = section(box, "                canvas.drawCircle(cx, cy, rad - dp(1), paint);",
                    "\n            } else {\n                canvas.drawCircle(cx, cy, rad, paint);")
    arcs = section(box, "                rect.set(cx - outerRad", "\n            }\n        }\n\n        if (roundProgress > 0)")
    fill = section(box, "                float sizeHalf = dp(size) / 2f;", "                Paint circlePaint =")
    disk = section(box[box.index("                Paint circlePaint ="):],
                   "                    rad -= dp(0.5f);\n                    canvas.drawCircle", "\n                }\n                canvas.restoreToCount")
    number = section(box, "                    if (textPaint == null) {\n                        textPaint = new TextPaint",
                     "\n                } else {\n                    path.reset();")
    (output / "ReferenceGallery.java").write_text(alert[:alert.index("package ")] + package + """
import android.animation.ObjectAnimator;
import android.graphics.*;
import android.text.TextPaint;
import android.view.View;
import androidx.core.math.MathUtils;

public final class ReferenceGallery {
    private static float density;
""" + dp + """
    private static final class Probe { float alpha; void setAlpha(float a) {alpha=a;} }
    private static final class LocaleController { static boolean isRTL = false; }
    private static final class Theme {
        static final int key_chat_attachPhotoBackground = 0x0C000000;
        static final Paint PAINT_CLEAR = new Paint(Paint.ANTI_ALIAS_FLAG);
        static { PAINT_CLEAR.setXfermode(new PorterDuffXfermode(PorterDuff.Mode.CLEAR)); }
    }
    private static final class AndroidUtilities {
        static Typeface bold() { return Typeface.create("sans-serif-medium", Typeface.NORMAL); }
""" + offset_color + """
    }
    private static int getThemedColor(int key) { return key; }
    private static float dpf2(float n) { return n * density; }
    private static float lerp(float a, float b, float t) { return a + (b-a)*t; }
    public static float width(float d, float pixels) {
        density = d;
""" + measure.replace("measureTextWidth()", "pixels") + """
    }
    public static float[] entrance(int a, float value) {
""" + appear + """
        return new float[] {scale, child.alpha};
    }
    public static ObjectAnimator tile(View container, boolean checked) {
""" + animator + """
        scaleX.setDuration(200);
        return scaleX;
    }
    private float progress;
    public void draw(Canvas canvas, float d, float frame, String checkedText, int accent, int surface) {
        density = d;
        this.progress = frame;
        boolean forbidden = false;
        boolean dialog = checkedText == null;
        int backgroundType = dialog ? 3 : 6, checkColorKey = Color.WHITE, strokeBackgroundKey = surface;
        float size = dialog ? 21 : 24;
        Rect bounds = new Rect(0, 0, dp(dialog ? 24 : 26), dp(dialog ? 24 : 26));
        RectF rect = new RectF();
        TextPaint textPaint = null;
        Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        Paint backgroundPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        backgroundPaint.setStyle(Paint.Style.STROKE);
        backgroundPaint.setStrokeWidth(dp(dialog ? 3 : 1.5f));
        backgroundPaint.setColor(dialog ? AndroidUtilities.getOffsetColor(0x00ffffff, surface, progress, 1f) : checkColorKey);
        paint.setColor(Theme.key_chat_attachPhotoBackground);
""" + geometry + """
        if (!dialog) {
""" + rings + """
        }
""" + arcs + """
        if (roundProgress > 0) {
            float checkProgress = progress < 0.5f ? 0.0f : (progress - 0.5f) / 0.5f;
            paint.setColor(accent);
""" + fill + """
                Paint circlePaint = paint;
""" + disk + """
                canvas.restoreToCount(restoreCount);
            if (checkProgress != 0 && dialog) {
                boolean cutCheck = false;
                float checkScale = 1f;
                Path path = new Path();
                Paint checkPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
                checkPaint.setColor(Color.WHITE);
                checkPaint.setStrokeCap(Paint.Cap.ROUND);
                checkPaint.setStyle(Paint.Style.STROKE);
                checkPaint.setStrokeJoin(Paint.Join.ROUND);
                checkPaint.setStrokeWidth(dp(1.9f));
""" + tick + """
            } else if (checkProgress != 0) {
""" + number + """
            }
        }
    }
}
""")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ui", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("resources", type=Path)
    options = parser.parse_args()
    generate(options.ui, options.output, options.resources)
