package com.pokke.music.data.remote

/**
 * User accounts / profiles / playlists / emblems.
 * Nali user/auth backend — Nakama nali project.
 */
object KokoroConfig {
    const val SUPABASE_URL = "https://bxeaxqswfgqrsqrjaoym.supabase.co"
    const val SUPABASE_PUBLISHABLE_KEY = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImJ4ZWF4cXN3ZmdxcnNxcmphb3ltIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTYyNjgzMzUsImV4cCI6MjExMTg0NDMzNX0.NWRJiDSJV8NY546Xm0gYwrJPaUuEATXm1ldX1fB-KPQ"
    const val SUPABASE_ANON_KEY = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImJ4ZWF4cXN3ZmdxcnNxcmphb3ltIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTYyNjgzMzUsImV4cCI6MjExMTg0NDMzNX0.NWRJiDSJV8NY546Xm0gYwrJPaUuEATXm1ldX1fB-KPQ"

    const val PROFILES = "/rest/v1/profiles"
    const val PLAYLISTS = "/rest/v1/playlists"
    const val FAVORITES = "/rest/v1/favorites"
    const val USER_SETTINGS = "/rest/v1/user_settings"
    const val TORI_USER_APP_STATE = "/rest/v1/tori_user_app_state"
    const val USER_EMBLEMS = "/rest/v1/user_emblems"
    const val MUSIC_SOURCES = "/rest/v1/music_sources"
    const val AUTH_SIGNUP = "/auth/v1/signup"
    const val AUTH_TOKEN = "/auth/v1/token?grant_type=password"
    const val AUTH_REFRESH = "/auth/v1/token?grant_type=refresh_token"
    const val AUTH_USER = "/auth/v1/user"
    const val AUTH_LOGOUT = "/auth/v1/logout"
    const val PLAYLIST_SONGS = "/rest/v1/playlist_songs"
}
