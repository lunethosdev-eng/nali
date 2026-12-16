package com.pokke.music

import android.app.Application
import androidx.media3.cast.Cast
import androidx.media3.common.util.UnstableApi

/** Initializes Media3 Cast once on the main process before player/service/UI creation. */
@OptIn(UnstableApi::class)
class NaliApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        Cast.getSingletonInstance(this).initialize()
    }
}
