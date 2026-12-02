import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:nali/services/onboarding_service.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/services/provider_service.dart';
import 'package:nali/services/supabase_service.dart';

/// Flujo completo de onboarding Pokke (bienvenida → auth → perfil → artists → tema → providers).
class OnboardingFlow extends StatefulWidget {
  const OnboardingFlow({super.key});

  @override
  State<OnboardingFlow> createState() => _OnboardingFlowState();
}

class _OnboardingFlowState extends State<OnboardingFlow>
    with TickerProviderStateMixin {
  /// 0 welcome auto · 1 choose · 2 login · 3 reg user · 4 nick · 5 photos
  /// 6 gender · 7 artists · 8 theme · 9 providers · 10 done
  int _step = 0;
  late final AnimationController _fade;
  final _email = TextEditingController();
  final _pass = TextEditingController();
  final _user = TextEditingController();
  final _nick = TextEditingController();
  bool _loading = false;
  String? _error;
  Timer? _welcomeTimer;

  // Artist search mock from local suggestions + history-ish
  final _artistCtrl = TextEditingController();
  final _suggestedArtists = const [
    'Bad Bunny',
    'Taylor Swift',
    'The Weeknd',
    'Billie Eilish',
    'Karol G',
    'Drake',
    'Mon Laferte',
    'Rosalía',
    'Peso Pluma',
    'Sabrina Carpenter',
    'Feid',
    'Lana Del Rey',
    'Arctic Monkeys',
    'Dua Lipa',
    'Rauw Alejandro',
  ];

  String t(String es, String en) =>
      SettingsService.instance.locale == 'en' ? en : es;

  OnboardingService get ob => OnboardingService.instance;

  @override
  void initState() {
    super.initState();
    _fade = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 480))
      ..forward();
    ob.load();
    // Welcome auto-advance 4s
    _welcomeTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && _step == 0) _go(1);
    });
  }

  @override
  void dispose() {
    _welcomeTimer?.cancel();
    _fade.dispose();
    _email.dispose();
    _pass.dispose();
    _user.dispose();
    _nick.dispose();
    _artistCtrl.dispose();
    super.dispose();
  }

  Future<void> _go(int step) async {
    await _fade.reverse();
    if (!mounted) return;
    setState(() {
      _step = step;
      _error = null;
    });
    _fade.forward();
    HapticFeedback.selectionClick();
  }

  Future<void> _finishToHome() async {
    await ob.complete();
    // Apply theme / glass / providers to live services
    try {
      // Apply provider toggles when APIs exist
      final ps = ProviderService.instance;
      final map = ob.providers;
      if (map['soundcloud'] == true) {
        try { await ps.setSoundCloudEnabled(true); } catch (_) {}
      }
    } catch (_) {}
    if (!mounted) return;
    Navigator.pushReplacementNamed(context, '/firstpage');
  }

  Future<void> _skipAll() async {
    await ob.skip();
    if (!mounted) return;
    Navigator.pushReplacementNamed(context, '/firstpage');
  }

  Future<void> _loginEmail() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await SupabaseService.signIn(
        email: _email.text.trim(),
        password: _pass.text,
      );
      if (!mounted) return;
      await _finishToHome();
    } catch (e) {
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _registerAndContinue() async {
    // Save profile fields; full sign-up can happen at end of flow or here if email set
    ob.username = _user.text.trim();
    ob.nickname = _nick.text.trim();
    await ob.saveDraft();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xff0c0c0e),
      body: SafeArea(
        child: FadeTransition(
          opacity: CurvedAnimation(parent: _fade, curve: Curves.easeOutCubic),
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 360),
            switchInCurve: const Cubic(0.22, 1, 0.36, 1),
            switchOutCurve: Curves.easeIn,
            child: KeyedSubtree(
              key: ValueKey(_step),
              child: _buildStep(),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStep() {
    switch (_step) {
      case 0:
        return _welcome();
      case 1:
        return _choose();
      case 2:
        return _login();
      case 3:
        return _regUsername();
      case 4:
        return _regNickname();
      case 5:
        return _regPhotos();
      case 6:
        return _regGender();
      case 7:
        return _regArtists();
      case 8:
        return _regTheme();
      case 9:
        return _regProviders();
      default:
        return _welcome();
    }
  }

  // ── 0 Welcome (auto, sin botones) ─────────────────────────────────
  Widget _welcome() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0.85, end: 1),
              duration: const Duration(milliseconds: 900),
              curve: const Cubic(0.22, 1, 0.36, 1),
              builder: (_, v, child) => Opacity(
                opacity: ((v - 0.85) / 0.15).clamp(0.0, 1.0),
                child: Transform.scale(scale: v, child: child),
              ),
              child: Container(
                width: 88,
                height: 88,
                decoration: BoxDecoration(
                  color: const Color(0xfffc3c44).withOpacity(0.15),
                  shape: BoxShape.circle,
                  border: Border.all(
                      color: const Color(0xfffc3c44).withOpacity(0.45),
                      width: 1.2),
                ),
                child: const Center(
                  child: Text(
                    'P',
                    style: TextStyle(
                      color: Color(0xfffc3c44),
                      fontSize: 42,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 28),
            Text(
              t('Bienvenido a Pokke', 'Welcome to Pokke'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 28,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.5,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              t(
                'Gracias por descargar la app.\nTu música, a tu manera.',
                'Thanks for downloading.\nYour music, your way.',
              ),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white.withOpacity(0.55),
                fontSize: 15,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 40),
            SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.white.withOpacity(0.35),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── 1 Elegir: login / register / skip ─────────────────────────────
  Widget _choose() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Spacer(),
          Text(
            t('¿Cómo quieres empezar?', 'How do you want to start?'),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 26,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            t(
              'Puedes entrar, crear cuenta o saltar y explorar.',
              'Sign in, create an account, or skip and explore.',
            ),
            style: TextStyle(color: Colors.white.withOpacity(0.5), fontSize: 14),
          ),
          const SizedBox(height: 36),
          _primaryBtn(
            t('Iniciar sesión', 'Sign in'),
            onTap: () => _go(2),
          ),
          const SizedBox(height: 12),
          _secondaryBtn(
            t('Registrarse', 'Sign up'),
            onTap: () => _go(3),
          ),
          const SizedBox(height: 20),
          TextButton(
            onPressed: _skipAll,
            child: Text(
              t('Saltar', 'Skip'),
              style: TextStyle(
                color: Colors.white.withOpacity(0.55),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const Spacer(),
        ],
      ),
    );
  }

  // ── 2 Login ───────────────────────────────────────────────────────
  Widget _login() {
    return _scrollForm(
      title: t('Iniciar sesión', 'Sign in'),
      children: [
        _field(_email, t('Correo', 'Email'),
            keyboard: TextInputType.emailAddress),
        const SizedBox(height: 12),
        _field(_pass, t('Contraseña', 'Password'), obscure: true),
        if (_error != null) ...[
          const SizedBox(height: 10),
          Text(_error!, style: const TextStyle(color: Color(0xfffc3c44))),
        ],
        const SizedBox(height: 20),
        _primaryBtn(
          t('Entrar', 'Continue'),
          loading: _loading,
          onTap: _loginEmail,
        ),
        const SizedBox(height: 24),
        Text(
          t('O continúa con', 'Or continue with'),
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 13),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          alignment: WrapAlignment.center,
          children: [
            _oauthChip('Google', Icons.g_mobiledata_rounded),
            _oauthChip('Apple', Icons.apple),
            _oauthChip('Microsoft', Icons.window_rounded),
            _oauthChip('Discord', Icons.discord),
          ],
        ),
        const SizedBox(height: 24),
        TextButton(
          onPressed: () => _go(1),
          child: Text(t('Volver', 'Back'),
              style: TextStyle(color: Colors.white.withOpacity(0.5))),
        ),
      ],
    );
  }

  Widget _oauthChip(String label, IconData icon) {
    final key = label.toLowerCase();
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () async {
        HapticFeedback.lightImpact();
        setState(() { _loading = true; _error = null; });
        try {
          final ok = await SupabaseService.signInWithOAuthProvider(key);
          if (!ok) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(t(
                    'No se pudo abrir $label. Revisa que el proveedor esté activo en Supabase Auth.',
                    'Could not open $label. Check the provider is enabled in Supabase Auth.',
                  )),
                ),
              );
            }
            return;
          }
          // Session completes via deep link / browser return
          if (mounted && SupabaseService.isLoggedIn) {
            await _finishToHome();
          }
        } catch (e) {
          if (mounted) {
            setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(_error!)),
            );
          }
        } finally {
          if (mounted) setState(() => _loading = false);
        }
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.06),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white.withOpacity(0.12)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Colors.white, size: 20),
            const SizedBox(width: 8),
            Text(label,
                style: const TextStyle(
                    color: Colors.white, fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }

  // ── 3 Username ────────────────────────────────────────────────────
  Widget _regUsername() {
    return _scrollForm(
      title: t('Elige tu usuario', 'Choose your username'),
      subtitle: t('Así te encontrarán en Pokke', 'How people will find you on Pokke'),
      children: [
        _field(_user, t('Usuario', 'Username')),
        const SizedBox(height: 20),
        _primaryBtn(t('Siguiente', 'Next'), onTap: () {
          if (_user.text.trim().length < 3) {
            setState(() => _error =
                t('Mínimo 3 caracteres', 'At least 3 characters'));
            return;
          }
          ob.username = _user.text.trim();
          ob.saveDraft();
          _go(4);
        }),
        if (_error != null) ...[
          const SizedBox(height: 10),
          Text(_error!, style: const TextStyle(color: Color(0xfffc3c44))),
        ],
        TextButton(
          onPressed: () => _go(1),
          child: Text(t('Volver', 'Back'),
              style: TextStyle(color: Colors.white.withOpacity(0.5))),
        ),
      ],
    );
  }

  // ── 4 Nickname ────────────────────────────────────────────────────
  Widget _regNickname() {
    return _scrollForm(
      title: t('Tu apodo', 'Your nickname'),
      subtitle: t('Nombre para mostrar (display name)', 'Display name'),
      children: [
        _field(_nick, t('Apodo / nickname', 'Nickname')),
        const SizedBox(height: 20),
        _primaryBtn(t('Siguiente', 'Next'), onTap: () {
          if (_nick.text.trim().isEmpty) {
            setState(() => _error = t('Escribe un apodo', 'Enter a nickname'));
            return;
          }
          ob.nickname = _nick.text.trim();
          ob.saveDraft();
          _go(5);
        }),
        TextButton(
          onPressed: () => _go(3),
          child: Text(t('Volver', 'Back'),
              style: TextStyle(color: Colors.white.withOpacity(0.5))),
        ),
      ],
    );
  }

  // ── 5 Photos ──────────────────────────────────────────────────────
  Widget _regPhotos() {
    return _scrollForm(
      title: t('Foto y banner', 'Photo & banner'),
      subtitle: t('Opcional — puedes cambiarlo después', 'Optional — change later anytime'),
      children: [
        Row(
          children: [
            Expanded(child: _pickTile(
              label: t('Perfil', 'Profile'),
              path: ob.profilePath,
              onPick: () async {
                final x = await ImagePicker()
                    .pickImage(source: ImageSource.gallery, imageQuality: 85);
                if (x != null) {
                  setState(() => ob.profilePath = x.path);
                  await ob.saveDraft();
                }
              },
            )),
            const SizedBox(width: 12),
            Expanded(child: _pickTile(
              label: 'Banner',
              path: ob.bannerPath,
              wide: true,
              onPick: () async {
                final x = await ImagePicker()
                    .pickImage(source: ImageSource.gallery, imageQuality: 85);
                if (x != null) {
                  setState(() => ob.bannerPath = x.path);
                  await ob.saveDraft();
                }
              },
            )),
          ],
        ),
        const SizedBox(height: 24),
        _primaryBtn(t('Siguiente', 'Next'), onTap: () => _go(6)),
        TextButton(
          onPressed: () => _go(4),
          child: Text(t('Volver', 'Back'),
              style: TextStyle(color: Colors.white.withOpacity(0.5))),
        ),
      ],
    );
  }

  Widget _pickTile({
    required String label,
    String? path,
    required VoidCallback onPick,
    bool wide = false,
  }) {
    return GestureDetector(
      onTap: onPick,
      child: Container(
        height: wide ? 100 : 120,
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.06),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white.withOpacity(0.12)),
          image: path != null
              ? DecorationImage(
                  image: FileImage(File(path)),
                  fit: BoxFit.cover,
                )
              : null,
        ),
        child: path == null
            ? Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.add_a_photo_outlined,
                      color: Colors.white.withOpacity(0.5)),
                  const SizedBox(height: 6),
                  Text(label,
                      style: TextStyle(
                          color: Colors.white.withOpacity(0.55), fontSize: 12)),
                ],
              )
            : null,
      ),
    );
  }

  // ── 6 Gender ──────────────────────────────────────────────────────
  Widget _regGender() {
    Widget chip(String id, String label) {
      final sel = ob.gender == id;
      return GestureDetector(
        onTap: () {
          setState(() => ob.gender = id);
          ob.saveDraft();
          HapticFeedback.selectionClick();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          decoration: BoxDecoration(
            color: sel
                ? const Color(0xfffc3c44).withOpacity(0.2)
                : Colors.white.withOpacity(0.06),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: sel
                  ? const Color(0xfffc3c44)
                  : Colors.white.withOpacity(0.12),
            ),
          ),
          child: Text(label,
              style: TextStyle(
                color: Colors.white,
                fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
              )),
        ),
      );
    }

    return _scrollForm(
      title: t('Género', 'Gender'),
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            chip('hombre', t('Hombre', 'Man')),
            chip('chica', t('Chica', 'Woman')),
            chip('otro', t('Otro', 'Other')),
          ],
        ),
        const SizedBox(height: 24),
        _primaryBtn(t('Siguiente', 'Next'), onTap: () {
          if (ob.gender.isEmpty) {
            setState(() =>
                _error = t('Elige una opción', 'Pick an option'));
            return;
          }
          _go(7);
        }),
        if (_error != null)
          Text(_error!, style: const TextStyle(color: Color(0xfffc3c44))),
        TextButton(
          onPressed: () => _go(5),
          child: Text(t('Volver', 'Back'),
              style: TextStyle(color: Colors.white.withOpacity(0.5))),
        ),
      ],
    );
  }

  // ── 7 Favorite artists ────────────────────────────────────────────
  Widget _regArtists() {
    final q = _artistCtrl.text.trim().toLowerCase();
    final list = _suggestedArtists
        .where((a) => q.isEmpty || a.toLowerCase().contains(q))
        .toList();
    return _scrollForm(
      title: t('Artistas favoritos', 'Favorite artists'),
      subtitle: t(
        'Elige de 5 a 10. Podrás seguir más dentro de la app.',
        'Pick 5–10. You can follow more inside the app.',
      ),
      children: [
        TextField(
          controller: _artistCtrl,
          onChanged: (_) => setState(() {}),
          style: const TextStyle(color: Colors.white),
          decoration: _dec(t('Buscar artista', 'Search artist')),
        ),
        const SizedBox(height: 12),
        if (ob.favoriteArtists.isNotEmpty)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: ob.favoriteArtists
                .map((a) => Chip(
                      label: Text(a),
                      backgroundColor: const Color(0xfffc3c44).withOpacity(0.2),
                      labelStyle: const TextStyle(color: Colors.white),
                      deleteIconColor: Colors.white70,
                      onDeleted: () {
                        setState(() => ob.favoriteArtists.remove(a));
                        ob.saveDraft();
                      },
                    ))
                .toList(),
          ),
        const SizedBox(height: 12),
        ...list.map((a) {
          final sel = ob.favoriteArtists.contains(a);
          return ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(a, style: const TextStyle(color: Colors.white)),
            trailing: Icon(
              sel ? Icons.check_circle : Icons.add_circle_outline,
              color: sel ? const Color(0xfffc3c44) : Colors.white38,
            ),
            onTap: () {
              setState(() {
                if (sel) {
                  ob.favoriteArtists.remove(a);
                } else if (ob.favoriteArtists.length < 10) {
                  ob.favoriteArtists.add(a);
                }
              });
              ob.saveDraft();
            },
          );
        }),
        const SizedBox(height: 16),
        _primaryBtn(t('Siguiente', 'Next'), onTap: () {
          if (ob.favoriteArtists.length < 3) {
            setState(() => _error =
                t('Elige al menos 3', 'Pick at least 3'));
            return;
          }
          _go(8);
        }),
        if (_error != null)
          Text(_error!, style: const TextStyle(color: Color(0xfffc3c44))),
        TextButton(
          onPressed: () => _go(6),
          child: Text(t('Volver', 'Back'),
              style: TextStyle(color: Colors.white.withOpacity(0.5))),
        ),
      ],
    );
  }

  // ── 8 Theme + liquid glass + accent ───────────────────────────────
  Widget _regTheme() {
    final accents = [
      0xfffc3c44,
      0xff7c5cff,
      0xff3dd6c6,
      0xffffb020,
      0xff4da3ff,
      0xffff6bcb,
    ];
    return _scrollForm(
      title: t('Personaliza Pokke', 'Customize Pokke'),
      subtitle: t(
        'Preview en vivo del home (placeholders)',
        'Live home preview (placeholders)',
      ),
      children: [
        // Mini home preview
        _homePreview(),
        const SizedBox(height: 20),
        Text(t('Tema', 'Theme'),
            style: const TextStyle(color: Colors.white70, fontSize: 13)),
        const SizedBox(height: 8),
        Row(
          children: [
            for (final m in ['dark', 'light', 'system'])
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: _themeChip(m),
                ),
              ),
          ],
        ),
        const SizedBox(height: 16),
        Text(t('Color de acento', 'Accent color'),
            style: const TextStyle(color: Colors.white70, fontSize: 13)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 10,
          children: accents.map((c) {
            final sel = ob.accentColor == c;
            return GestureDetector(
              onTap: () {
                setState(() => ob.accentColor = c);
                ob.saveDraft();
              },
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: Color(c),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: sel ? Colors.white : Colors.transparent,
                    width: 2.5,
                  ),
                ),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 16),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(t('Liquid Glass', 'Liquid Glass'),
              style: const TextStyle(color: Colors.white)),
          subtitle: Text(
            t('Efecto cristal en nav y paneles', 'Glass on nav and panels'),
            style: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 12),
          ),
          value: ob.liquidGlass,
          activeColor: Color(ob.accentColor),
          onChanged: (v) {
            setState(() => ob.liquidGlass = v);
            ob.saveDraft();
          },
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(t('Funciones experimentales', 'Experimental features'),
              style: const TextStyle(color: Colors.white)),
          value: ob.experimental,
          activeColor: Color(ob.accentColor),
          onChanged: (v) {
            setState(() => ob.experimental = v);
            ob.saveDraft();
          },
        ),
        const SizedBox(height: 12),
        Text(t('Stickers del home (PNG)', 'Home stickers (PNG)'),
            style: const TextStyle(color: Colors.white70, fontSize: 13)),
        const SizedBox(height: 8),
        Text(
          t(
            'El recorte automático de fondo se aplicará en una pasada con ML en dispositivo. Por ahora se guardan PNG tal cual.',
            'Auto background removal lands in a later on-device ML pass. PNGs are stored as-is for now.',
          ),
          style: TextStyle(color: Colors.white.withOpacity(0.4), fontSize: 11),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final path in ob.stickerPaths)
              Stack(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.file(File(path), width: 56, height: 56, fit: BoxFit.cover),
                  ),
                  Positioned(
                    right: -4,
                    top: -4,
                    child: IconButton(
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      icon: const Icon(Icons.close, size: 16, color: Colors.white),
                      onPressed: () {
                        setState(() => ob.stickerPaths.remove(path));
                        ob.saveDraft();
                      },
                    ),
                  ),
                ],
              ),
            GestureDetector(
              onTap: () async {
                final x = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 90);
                if (x != null) {
                  setState(() => ob.stickerPaths.add(x.path));
                  await ob.saveDraft();
                }
              },
              child: Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.06),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.white24),
                ),
                child: const Icon(Icons.add, color: Colors.white54),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _primaryBtn(t('Siguiente', 'Next'), onTap: () => _go(9)),
        TextButton(
          onPressed: () => _go(7),
          child: Text(t('Volver', 'Back'),
              style: TextStyle(color: Colors.white.withOpacity(0.5))),
        ),
      ],
    );
  }

  Widget _themeChip(String mode) {
    final labels = {
      'dark': t('Oscuro', 'Dark'),
      'light': t('Claro', 'Light'),
      'system': t('Sistema', 'System'),
    };
    final sel = ob.themeMode == mode;
    return GestureDetector(
      onTap: () {
        setState(() => ob.themeMode = mode);
        ob.saveDraft();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: sel
              ? Color(ob.accentColor).withOpacity(0.22)
              : Colors.white.withOpacity(0.06),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: sel ? Color(ob.accentColor) : Colors.white12,
          ),
        ),
        child: Text(
          labels[mode]!,
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white, fontSize: 13),
        ),
      ),
    );
  }

  Widget _homePreview() {
    final accent = Color(ob.accentColor);
    return Container(
      height: 160,
      decoration: BoxDecoration(
        color: ob.themeMode == 'light'
            ? const Color(0xfff2f2f4)
            : const Color(0xff141416),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withOpacity(0.08)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Positioned(
            left: 16,
            top: 16,
            child: Text(
              'Home',
              style: TextStyle(
                color: ob.themeMode == 'light' ? Colors.black87 : Colors.white,
                fontWeight: FontWeight.w800,
                fontSize: 18,
              ),
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            top: 48,
            child: Row(
              children: List.generate(
                3,
                (i) => Expanded(
                  child: Container(
                    margin: EdgeInsets.only(right: i < 2 ? 8 : 0),
                    height: 56,
                    decoration: BoxDecoration(
                      color: accent.withOpacity(0.15 + i * 0.05),
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (ob.liquidGlass)
            Positioned(
              left: 24,
              right: 24,
              bottom: 14,
              child: Container(
                height: 36,
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: Colors.white.withOpacity(0.18)),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ── 9 Providers ───────────────────────────────────────────────────
  Widget _regProviders() {
    final items = [
      ('youtube_music', 'YouTube Music',
          t('Catálogo amplio y streams', 'Large catalog & streams')),
      ('soundcloud', 'SoundCloud',
          t('Tracks independientes', 'Indie tracks')),
      ('spotify', 'Spotify', t('Previews y enlaces', 'Previews & links')),
      ('deezer', 'Deezer', t('Metadata y covers', 'Metadata & covers')),
      ('apple_music', 'Apple Music',
          t('Canvas y previews', 'Canvas & previews')),
    ];
    return _scrollForm(
      title: t('Proveedores de música', 'Music providers'),
      subtitle: t(
        'Activa los que quieras usar. Puedes cambiarlos en Ajustes.',
        'Enable the ones you want. Change anytime in Settings.',
      ),
      children: [
        ...items.map((e) {
          final on = ob.providers[e.$1] ?? false;
          return SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(e.$2, style: const TextStyle(color: Colors.white)),
            subtitle: Text(e.$3,
                style: TextStyle(
                    color: Colors.white.withOpacity(0.45), fontSize: 12)),
            value: on,
            activeColor: Color(ob.accentColor),
            onChanged: (v) {
              setState(() => ob.providers[e.$1] = v);
              ob.saveDraft();
            },
          );
        }),
        const SizedBox(height: 20),
        _primaryBtn(
          t('Entrar a Pokke', 'Enter Pokke'),
          onTap: _finishToHome,
        ),
        TextButton(
          onPressed: () => _go(8),
          child: Text(t('Volver', 'Back'),
              style: TextStyle(color: Colors.white.withOpacity(0.5))),
        ),
      ],
    );
  }

  // ── Shared UI ─────────────────────────────────────────────────────
  Widget _scrollForm({
    required String title,
    String? subtitle,
    required List<Widget> children,
  }) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
      children: [
        Text(title,
            style: const TextStyle(
                color: Colors.white,
                fontSize: 24,
                fontWeight: FontWeight.w800)),
        if (subtitle != null) ...[
          const SizedBox(height: 6),
          Text(subtitle,
              style: TextStyle(
                  color: Colors.white.withOpacity(0.5), fontSize: 13)),
        ],
        const SizedBox(height: 24),
        ...children,
      ],
    );
  }

  InputDecoration _dec(String hint) => InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(color: Colors.white.withOpacity(0.35)),
        filled: true,
        fillColor: Colors.white.withOpacity(0.06),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: Colors.white.withOpacity(0.1)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: Colors.white.withOpacity(0.1)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: Color(0xfffc3c44)),
        ),
      );

  Widget _field(TextEditingController c, String hint,
      {bool obscure = false, TextInputType? keyboard}) {
    return TextField(
      controller: c,
      obscureText: obscure,
      keyboardType: keyboard,
      style: const TextStyle(color: Colors.white),
      decoration: _dec(hint),
    );
  }

  Widget _primaryBtn(String label,
      {required VoidCallback onTap, bool loading = false}) {
    return SizedBox(
      height: 52,
      child: FilledButton(
        onPressed: loading ? null : onTap,
        style: FilledButton.styleFrom(
          backgroundColor: const Color(0xfffc3c44),
          foregroundColor: Colors.white,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
        child: loading
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: Colors.white),
              )
            : Text(label,
                style:
                    const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
      ),
    );
  }

  Widget _secondaryBtn(String label, {required VoidCallback onTap}) {
    return SizedBox(
      height: 52,
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          foregroundColor: Colors.white,
          side: BorderSide(color: Colors.white.withOpacity(0.2)),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
        child: Text(label,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
      ),
    );
  }
}
