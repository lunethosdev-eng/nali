package com.pokke.app

import android.app.Activity
import android.os.Bundle
import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.view.Gravity
import android.view.View
import android.widget.*
import android.graphics.drawable.GradientDrawable

class NaliIncomingCallActivity : Activity() {
    private fun pill(color: Int, radius: Float = 28f) = GradientDrawable().apply { setColor(color); cornerRadius = radius }
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (android.os.Build.VERSION.SDK_INT >= 27) setShowWhenLocked(true)
        if (android.os.Build.VERSION.SDK_INT >= 27) setTurnScreenOn(true)
        window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON or android.view.WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or android.view.WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON)
        window.statusBarColor = Color.BLACK; window.navigationBarColor = Color.BLACK
        window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_FULLSCREEN or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
        val callId = intent.getStringExtra("call_id") ?: ""
        val caller = intent.getStringExtra("caller_name") ?: "Llamada entrante"
        val root = LinearLayout(this).apply { orientation=LinearLayout.VERTICAL; gravity=Gravity.CENTER; setPadding(28,50,28,40); setBackgroundColor(Color.rgb(18,18,20)) }
        val avatar = TextView(this).apply { text="●"; textSize=52f; gravity=Gravity.CENTER; setTextColor(Color.WHITE); background=pill(Color.rgb(48,55,65),120f); layoutParams=LinearLayout.LayoutParams(116,116).apply { gravity=Gravity.CENTER; bottomMargin=24 } }
        val name = TextView(this).apply { text=caller; textSize=27f; setTextColor(Color.WHITE); typeface=Typeface.DEFAULT_BOLD; gravity=Gravity.CENTER }
        val subtitle = TextView(this).apply { text="Llamada entrante"; textSize=15f; setTextColor(Color.LTGRAY); gravity=Gravity.CENTER }
        val spacer = View(this).apply { layoutParams=LinearLayout.LayoutParams(1,0,1f) }
        val quick = LinearLayout(this).apply { orientation=LinearLayout.HORIZONTAL; gravity=Gravity.CENTER; weightSum=2f }
        fun quickAction(label:String, action:String) = TextView(this).apply { text=label; textSize=15f; setTextColor(Color.WHITE); gravity=Gravity.CENTER; setPadding(16,16,16,16); setOnClickListener { openMain(callId,action) }; layoutParams=LinearLayout.LayoutParams(0,62,1f) }
        quick.addView(quickAction("◷  Recordarme", "remind")); quick.addView(quickAction("▢  Mensaje", "message"))
        val sliderLabel = TextView(this).apply { text="Desliza para contestar"; textSize=15f; gravity=Gravity.CENTER; setTextColor(Color.WHITE); setPadding(0,20,0,12) }
        val slider = SeekBar(this).apply { max=100; progress=0; progressTintList=android.content.res.ColorStateList.valueOf(Color.rgb(50,210,100)); thumbTintList=android.content.res.ColorStateList.valueOf(Color.WHITE); progressBackgroundTintList=android.content.res.ColorStateList.valueOf(Color.DKGRAY); setOnSeekBarChangeListener(object: SeekBar.OnSeekBarChangeListener { override fun onProgressChanged(s:SeekBar?,p:Int,user:Boolean) { if(user && p>=92) { openMain(callId,"accept"); finish() } }; override fun onStartTrackingTouch(s:SeekBar?){}; override fun onStopTrackingTouch(s:SeekBar?) { if((s?.progress?:0)<92) s?.progress=0 } }) }
        val decline = Button(this).apply { text="Rechazar"; setTextColor(Color.WHITE); background=pill(Color.rgb(220,55,60)); setOnClickListener { openMain(callId,"decline"); finish() } }
        root.addView(avatar); root.addView(name); root.addView(subtitle); root.addView(spacer); root.addView(quick); root.addView(sliderLabel); root.addView(slider,LinearLayout.LayoutParams(-1,64)); root.addView(decline,LinearLayout.LayoutParams(-1,56).apply { topMargin=18 })
        setContentView(root)
    }
    private fun openMain(id:String, action:String) { startActivity(Intent(this, MainActivity::class.java).apply { flags=Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP; putExtra("nali_call_id",id); putExtra("nali_call_action",action) }) }
}
