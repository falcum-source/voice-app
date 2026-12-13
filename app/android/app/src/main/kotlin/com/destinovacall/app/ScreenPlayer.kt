package com.destinovacall.app

import android.app.Activity
import android.app.PictureInPictureParams
import android.content.pm.PackageManager
import android.graphics.Color
import android.os.Build
import android.util.Rational
import android.view.Gravity
import android.view.ViewGroup
import android.widget.FrameLayout
import com.cloudwebrtc.webrtc.FlutterWebRTCPlugin
import com.cloudwebrtc.webrtc.utils.EglUtils
import org.webrtc.RendererCommon
import org.webrtc.SurfaceViewRenderer
import org.webrtc.VideoTrack

// Keep the Flutter navigation stack intact behind an opaque, video-only window.
class ScreenPlayer(private val activity: Activity) {
    private val supported = Build.VERSION.SDK_INT >= 26 &&
        activity.packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
    private var trackId: String? = null
    private var track: VideoTrack? = null
    private var renderer: SurfaceViewRenderer? = null
    private var cover: FrameLayout? = null

    fun watch(id: String?) {
        if (!supported || Build.VERSION.SDK_INT < 26) return
        trackId = id
        if (Build.VERSION.SDK_INT >= 31) {
            activity.setPictureInPictureParams(
                PictureInPictureParams.Builder()
                    .setAspectRatio(Rational(16, 9))
                    .setAutoEnterEnabled(id != null)
                    .build()
            )
        }
        if (activity.isInPictureInPictureMode) {
            show()
            if (id == null) activity.moveTaskToBack(true)
        }
    }

    // Android 12+ handles the Home gesture itself. Back from the root of a call is explicit.
    fun enter(): Boolean {
        if (Build.VERSION.SDK_INT < 26 || trackId == null || activity.isInPictureInPictureMode) return false
        return try {
            activity.enterPictureInPictureMode(
                PictureInPictureParams.Builder().setAspectRatio(Rational(16, 9)).build()
            )
        } catch (_: IllegalStateException) {
            false // The activity already left the foreground.
        }
    }

    fun show() {
        detach()
        val background = cover ?: FrameLayout(activity).also {
            it.setBackgroundColor(Color.BLACK)
            activity.addContentView(it, ViewGroup.LayoutParams(-1, -1))
            cover = it
        }
        val id = trackId ?: return
        try {
            attach(background, id)
        } catch (_: IllegalStateException) {
            // The share can end while Android is animating the transition.
            detach()
        }
    }

    private fun attach(background: FrameLayout, id: String) {
        val video = FlutterWebRTCPlugin.sharedSingleton?.getTrackForId(id, null) as? VideoTrack ?: return
        val view = SurfaceViewRenderer(activity)
        renderer = view
        view.setZOrderMediaOverlay(true)
        view.init(EglUtils.getRootEglBaseContext(), null)
        view.setScalingType(RendererCommon.ScalingType.SCALE_ASPECT_FIT)
        background.addView(view, FrameLayout.LayoutParams(-1, -1, Gravity.CENTER))
        track = video
        video.addSink(view)
    }

    private fun detach() {
        renderer?.let {
            // The peer connection may already have disposed this track.
            try { track?.removeSink(it) } catch (_: IllegalStateException) {}
            cover?.removeView(it)
            it.release()
        }
        renderer = null
        track = null
    }

    fun hide() {
        detach()
        cover?.let { (it.parent as? ViewGroup)?.removeView(it) }
        cover = null
    }
}
