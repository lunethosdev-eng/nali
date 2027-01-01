import 'package:flutter/material.dart';
import 'package:nali/services/provider_service.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/services/spotify_service.dart';
import 'package:nali/widgets/liquid_glass.dart';
import 'package:nali/screens/custom_providers_screen.dart';
import 'package:nali/services/discord_connector_service.dart';

/// Phase 2 – Complete Settings → Proveedores section.
///
/// Rules enforced:
/// - Supabase is always on (primary backend). Switch is disabled.
/// - YouTube Music starts OFF. Only the user can turn it on.
/// - Spotify shows connection status from SpotifyService + enable toggle.
/// - SoundCloud resolves full tracks and MP3 download via the Edge Function.
class SettingsProvidersSection extends StatefulWidget {
  const SettingsProvidersSection({super.key, this.lyrics = false});
  final bool lyrics;

  @override
  State<SettingsProvidersSection> createState() => _SettingsProvidersSectionState();
}

class _SettingsProvidersSectionState extends State<SettingsProvidersSection> with WidgetsBindingObserver {
  String t(String es, String en) =>
      SettingsService.instance.locale == 'en' ? en : es;

  // Keep this list aligned with LyricsSource.offered in BitChord. These are
  // actual native player sources; Flutter-only fallbacks are not advertised as
  // if the Kotlin player could select them.
  static const _lyricsOptions = <(String, String, String)>[
    ('lrc_red', 'lrc.red', 'Apple Music · sincronización por sílaba'),
    ('bini_lyrics', 'BiniLyrics', 'Coincidencia por grabación'),
    ('better_lyrics', 'BetterLyrics', 'Apple Music · palabra por palabra'),
    ('better_lyrics_portato', 'BetterLyrics Portato', 'QQ Music · karaoke'),
    ('paxsenix', 'PaxSenix', 'Apple Music · sin clave'),
    ('paxsenix_spotify', 'PaxSenix: Spotify', 'Letras de Spotify · requiere API compatible'),
    ('paxsenix_musixmatch', 'PaxSenix: Musixmatch', 'Musixmatch · requiere API compatible'),
    ('lyrics_plus', 'LyricsPlus', 'Sincronización comunitaria'),
    ('unison', 'Unison', 'Aportaciones de oyentes'),
    ('youtube_transcript', 'YouTube captions', 'Subtítulos del vídeo actual'),
    ('youtube_music', 'YouTube Music', 'Letras de la pestaña Lyrics'),
    ('kugou', 'KuGou', 'Letras LRC'),
    ('lrclib', 'LRCLIB', 'Letras sincronizadas y texto'),
    ('musixmatch', 'Musixmatch', 'Catálogo de letras'),
    ('genius', 'Genius', 'Texto sin sincronización'),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      SettingsService.instance.reloadLyricsPreferences().then((_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([ProviderService.instance]),
      builder: (context, _) {
        final ps = ProviderService.instance;
        final spotify = SpotifyService.instance;
        final locale = SettingsService.instance.locale;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
if (!widget.lyrics) ...[
            _sectionTitle(t('Proveedores musicales', 'Music providers')),
            const SizedBox(height: 8),
            Text(
              t(
                'Elige qué fuentes de música puede usar Nali. Supabase es siempre la fuente principal.',
                'Choose which music sources Nali can use. Supabase is always the primary source.',
              ),
              style: TextStyle(color: Colors.white.withOpacity(0.55), fontSize: 13),
            ),
            const SizedBox(height: 18),

            // ── SUPABASE (always on) ───────────────────────────────
            _providerCard(
              icon: Icons.cloud_done_rounded,
              iconColor: const Color(0xff6ed6b1),
              title: 'Supabase',
              subtitle: ps.statusText('supabase', locale: locale),
              value: true,
              onChanged: null,
              trailingLabel: t('Principal', 'Primary'),
            ),
            const SizedBox(height: 10),

            // ── YOUTUBE MUSIC (OFF by default) ─────────────────────
            _providerCard(
              icon: Icons.play_circle_outline_rounded,
              iconColor: const Color(0xffff4444),
              title: 'YouTube Music',
              subtitle: ps.statusText('youtube_music', locale: locale),
              value: ps.youtubeMusicEnabled,
              onChanged: (v) => ps.setYoutubeMusicEnabled(v),
            ),
            const SizedBox(height: 10),

            // ── SPOTIFY ────────────────────────────────────────────
            _providerCard(
              icon: Icons.library_music_rounded,
              iconColor: const Color(0xFF1DB954),
              title: 'Spotify',
              subtitle: ps.statusText('spotify', locale: locale),
              value: ps.spotifyEnabled,
              onChanged: (v) => ps.setSpotifyEnabled(v),
              extra: spotify.isLinked
                  ? Padding(
                      padding: const EdgeInsets.only(left: 16, right: 16, bottom: 12),
                      child: Row(
                        children: [
                          if (spotify.profileImage != null &&
                              spotify.profileImage!.isNotEmpty)
                            CircleAvatar(
                              radius: 12,
                              backgroundImage: NetworkImage(spotify.profileImage!),
                            )
                          else
                            const Icon(Icons.person, size: 18, color: Colors.white54),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              spotify.displayName ?? t('Cuenta conectada', 'Linked account'),
                              style: TextStyle(
                                color: Colors.white.withOpacity(0.7),
                                fontSize: 12,
                              ),
                            ),
                          ),
                          Text(
                            t('Conectado', 'Connected'),
                            style: const TextStyle(
                              color: Color(0xFF1DB954),
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    )
                  : null,
            ),
            const SizedBox(height: 10),

            _providerCard(
              icon: Icons.library_music_rounded,
              iconColor: Colors.white,
              title: 'Apple Music / iTunes',
              subtitle: t('Búsqueda pública · avances oficiales', 'Public search · official previews'),
              value: ps.appleMusicEnabled,
              onChanged: (v) => ps.setAppleMusicEnabled(v),
            ),
            const SizedBox(height: 10),
            _providerCard(
              icon: Icons.graphic_eq_rounded,
              iconColor: const Color(0xffef5b24),
              title: 'Deezer',
              subtitle: t('Catálogo público · avances de 30 segundos', 'Public catalog · 30-second previews'),
              value: ps.deezerEnabled,
              onChanged: (v) => ps.setDeezerEnabled(v),
            ),
            const SizedBox(height: 10),
            _providerCard(
              icon: Icons.library_music_outlined,
              iconColor: const Color(0xffb5a3e8),
              title: 'Internet Archive',
              subtitle: t('Música abierta y de dominio público · reproducción directa', 'Openly licensed and public-domain audio · direct playback'),
              value: ps.internetArchiveEnabled,
              onChanged: (v) => ps.setInternetArchiveEnabled(v),
            ),

            // ── SOUNDCLOUD ────────────────────────────────────────
            _providerCard(
              icon: Icons.cloud_queue_rounded,
              iconColor: const Color(0xffff6a35),
              title: 'SoundCloud',
              subtitle: ps.statusText('soundcloud', locale: locale),
              value: ps.soundCloudEnabled,
              onChanged: (v) => ps.setSoundCloudEnabled(v),
            ),
            _providerCard(
              icon: Icons.graphic_eq_rounded,
              iconColor: const Color(0xffCC33FF),
              title: 'Audius',
              subtitle: t('Catálogo abierto · streams completos sin API key', 'Open catalog · full streams, no API key'),
              value: ps.audiusEnabled,
              onChanged: (v) => ps.setAudiusEnabled(v),
            ),
            _providerCard(
              icon: Icons.library_music_rounded,
              iconColor: const Color(0xff2C5364),
              title: 'Jamendo',
              subtitle: t('Creative Commons · Client ID gratis en developer.jamendo.com', 'Creative Commons · free Client ID at developer.jamendo.com'),
              value: ps.jamendoEnabled,
              onChanged: (v) => ps.setJamendoEnabled(v),
            ),
            _providerCard(
              icon: Icons.album_rounded,
              iconColor: const Color(0xff1DA0C3),
              title: 'Bandcamp',
              subtitle: t('Pega un enlace de track en la búsqueda', 'Paste a track URL into search'),
              value: ps.bandcampEnabled,
              onChanged: (v) => ps.setBandcampEnabled(v),
            ),
            const SizedBox(height: 8),
            Text(
              t(
                'Canciones completas y descarga MP3 sin Client ID ni servidor extra. '
                'Pega un enlace de soundcloud.com en la búsqueda para cargar la pista.',
                'Full tracks and MP3 download without Client ID or extra server. '
                'Paste a soundcloud.com link into search to load a track.',
              ),
              style: TextStyle(color: Colors.white.withOpacity(.48), fontSize: 12, height: 1.4),
            ),
            const SizedBox(height: 18),
            OutlinedButton.icon(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CustomProvidersScreen())),
              icon: const Icon(Icons.extension_rounded),
              label: Text(t('Proveedores personalizados', 'Custom providers')),
              style: OutlinedButton.styleFrom(foregroundColor: Colors.white, minimumSize: const Size.fromHeight(48)),
            ),
            const SizedBox(height: 24),
            _sectionTitle(t('Conectores', 'Connectors')),
            const SizedBox(height: 10),
            AnimatedBuilder(
              animation: DiscordConnectorService.instance,
              builder: (context, _) {
                final discord = DiscordConnectorService.instance;
                return _providerCard(
                  icon: Icons.chat_bubble_outline_rounded,
                  iconColor: const Color(0xff5865F2),
                  title: 'Discord · POLIC',
                  subtitle: t('Vincula tu cuenta, personaliza tu tarjeta y sincroniza lo que escuchas.', 'Link your account, customize your card and sync what you listen to.'),
                  value: discord.syncEnabled,
                  onChanged: (v) => discord.setSyncEnabled(v),
                  extra: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: Wrap(spacing: 8, runSpacing: 8, children: [
                      OutlinedButton.icon(
                        onPressed: discord.busy ? null : () async {
                          try { await discord.connectDiscord(); }
                          catch (e) { if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString()))); }
                        },
                        icon: const Icon(Icons.link_rounded, size: 16),
                        label: Text(t('Conectar Discord', 'Connect Discord')),
                      ),
                      OutlinedButton.icon(
                        onPressed: () async {
                          try { await discord.openCustomize(); }
                          catch (e) { if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString()))); }
                        },
                        icon: const Icon(Icons.palette_outlined, size: 16),
                        label: Text(t('Personalizar tarjeta', 'Customize card')),
                      ),
                      TextButton(
                        onPressed: () async {
                          try {
                            final themes = await discord.availableThemes();
                            if (!context.mounted) return;
                            showDialog(context: context, builder: (_) => AlertDialog(
                              backgroundColor: const Color(0xff202026),
                              title: Text(t('Temas disponibles', 'Available themes'), style: const TextStyle(color: Colors.white)),
                              content: SizedBox(width: 340, child: ListView(shrinkWrap: true, children: themes.map((theme) => ListTile(
                                title: Text((theme['name'] ?? theme['label'] ?? theme['id'] ?? 'Tema').toString(), style: const TextStyle(color: Colors.white)),
                                subtitle: Text((theme['description'] ?? '').toString(), style: const TextStyle(color: Colors.white54)),
                              )).toList())),
                            ));
                          } catch (e) { if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString()))); }
                        },
                        child: Text(t('Ver temas', 'Browse themes')),
                      ),
                    ]),
                  ),
                );
              },
            ),

            const SizedBox(height: 24),
            ],
            if (widget.lyrics) ...[
            _sectionTitle(t('Proveedores de letras', 'Lyrics providers')),
            const SizedBox(height: 10),
            _infoBox(
              t(
                'Elige un proveedor principal. Los demás, si los marcas como backup, se usan solo cuando el principal no encuentra letra.',
                'Pick one primary provider. Backups are only tried when the primary finds nothing.',
              ),
            ),
            const SizedBox(height: 10),
            ..._lyricsOptions.map((opt) {
              final id = opt.$1;
              final title = opt.$2;
              final sub = opt.$3;
              final s = SettingsService.instance;
              final isPrimary = s.primaryLyricsProvider == id;
              final isBackup = s.lyricsBackupProviders.contains(id);
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Material(
                  color: const Color(0xFF1A1A1E),
                  borderRadius: BorderRadius.circular(14),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () async {
                      s.primaryLyricsProvider = id;
                      await s.save();
                      setState(() {});
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      child: Row(
                        children: [
                          Icon(
                            isPrimary ? Icons.radio_button_checked : Icons.radio_button_off,
                            color: isPrimary ? const Color(0xfffc3c44) : Colors.white38,
                            size: 22,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                                Text(sub, style: TextStyle(color: Colors.white.withOpacity(0.5), fontSize: 12)),
                                if (isPrimary)
                                  Text(t('Principal', 'Primary'),
                                      style: const TextStyle(color: Color(0xfffc3c44), fontSize: 11, fontWeight: FontWeight.w600)),
                              ],
                            ),
                          ),
                          if (!isPrimary)
                            FilterChip(
                              label: Text(t('Backup', 'Backup'), style: const TextStyle(fontSize: 11)),
                              selected: isBackup,
                              onSelected: (v) async {
                                final list = List<String>.from(s.lyricsBackupProviders);
                                if (v) {
                                  if (!list.contains(id)) list.add(id);
                                } else {
                                  list.remove(id);
                                }
                                s.lyricsBackupProviders = list;
                                await s.save();
                                setState(() {});
                              },
                              selectedColor: const Color(0xfffc3c44).withOpacity(0.25),
                              checkmarkColor: const Color(0xfffc3c44),
                              labelStyle: TextStyle(color: isBackup ? Colors.white : Colors.white54),
                              backgroundColor: Colors.white10,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const CustomProvidersScreen()),
              ),
              icon: const Icon(Icons.playlist_add_rounded),
              label: Text(t('Agregar proveedor de letras', 'Add lyrics provider')),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                minimumSize: const Size.fromHeight(46),
              ),
            ),

            const SizedBox(height: 22),
            _infoBox(
              t(
                'YouTube Music, SoundCloud e Internet Archive solo se consultan cuando están activados. '
                'Supabase sigue siendo la fuente principal. Las descargas MP3 de SoundCloud se generan '
                'en el propio dispositivo a partir del stream progresivo que devuelve la Edge Function.',
                'YouTube Music, SoundCloud and Internet Archive are queried only when enabled. '
                'Supabase remains the primary source. SoundCloud MP3 downloads are generated '
                'on the device from the progressive stream returned by the Edge Function.',
              ),
            ),
            ],
          ],
        );
      },
    );
  }


  Widget _lyricsSourceChip(String title, String subtitle) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.05),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withOpacity(0.08)),
      ),
      child: Row(
        children: [
          const Icon(Icons.lyrics_rounded, color: Color(0xfffc3c44), size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: const TextStyle(
                        color: Colors.white, fontWeight: FontWeight.w700)),
                Text(subtitle,
                    style: TextStyle(
                        color: Colors.white.withOpacity(0.5), fontSize: 12)),
              ],
            ),
          ),
          Icon(Icons.check_circle_rounded,
              color: Colors.green.withOpacity(0.85), size: 18),
        ],
      ),
    );
  }

  Widget _providerCard({
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool>? onChanged,
    String? trailingLabel,
    Widget? extra,
    bool disabled = false,
  }) {
    return LiquidGlass(
      borderRadius: BorderRadius.circular(14),
      child: Column(
        children: [
          SwitchListTile(
            secondary: Icon(icon, color: disabled ? Colors.white24 : iconColor),
            title: Text(
              title,
              style: TextStyle(
                color: disabled ? Colors.white38 : Colors.white,
                fontWeight: FontWeight.w600,
              ),
            ),
            subtitle: Text(
              subtitle,
              style: TextStyle(
                color: Colors.white.withOpacity(disabled ? 0.3 : 0.5),
                fontSize: 12,
              ),
            ),
            value: value,
            activeColor: iconColor,
            onChanged: disabled ? null : onChanged,
          ),
          if (trailingLabel != null)
            Padding(
              padding: const EdgeInsets.only(left: 16, right: 16, bottom: 10),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: iconColor.withOpacity(0.15),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    trailingLabel,
                    style: TextStyle(
                      color: iconColor,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          if (extra != null) extra,
        ],
      ),
    );
  }

  Widget _sectionTitle(String text) {
    return Text(
      text,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 15,
        fontWeight: FontWeight.w700,
      ),
    );
  }

  Widget _infoBox(String message) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withOpacity(0.08)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.info_outline_rounded, color: Colors.white54, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(color: Colors.white60, fontSize: 12, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}
