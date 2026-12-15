// Nali Plugin Store — Core models
// Compatible with existing Tori community plugin format + Nali extensions.
// Do not execute arbitrary code from community packages.

enum PluginCategory {
  themes,
  animations,
  audio,
  player,
  playerThemes,
  backgrounds,
  profileCards,
  customization,
  social,
  utilities,
}

extension PluginCategoryDatabaseKey on PluginCategory {
  String get databaseKey => switch (this) {
        PluginCategory.themes => 'themes',
        PluginCategory.animations => 'animations',
        PluginCategory.audio => 'audio',
        PluginCategory.player => 'player',
        PluginCategory.playerThemes => 'player_themes',
        PluginCategory.backgrounds => 'backgrounds',
        PluginCategory.profileCards => 'profile_cards',
        PluginCategory.customization => 'customization',
        PluginCategory.social => 'social',
        PluginCategory.utilities => 'utilities',
      };
}

enum PluginStatus {
  draft,
  submitted,
  analyzing,
  pendingHumanReview,
  approved,
  rejected,
  published,
  suspended,
  withdrawn,
}

enum RiskLevel {
  low,
  moderate,
  high,
  critical,
}

enum PluginCapability {
  uiTheme,
  uiHomeWidgets,
  uiIcons,
  audioVisualizer,
  playerExtension,
  lyricsProvider,
  musicProvider,
  social,
  utility,
  notifications,
  limitedStorage,
  network,
}

class PluginManifest {
  final String id;
  final String name;
  final String version;
  final String developerId;
  final String developerName;
  final PluginCategory category;
  final String description;
  final List<PluginCapability> capabilities;
  final List<String> permissions;
  final String? iconUrl;
  final String? bannerUrl;
  final String? demoVideoUrl;
  final String minAppVersion;
  final int packageSizeBytes;
  final String? sha256;
  final Map<String, dynamic>? metadata;

  const PluginManifest({
    required this.id,
    required this.name,
    required this.version,
    required this.developerId,
    required this.developerName,
    required this.category,
    required this.description,
    this.capabilities = const [],
    this.permissions = const [],
    this.iconUrl,
    this.bannerUrl,
    this.demoVideoUrl,
    this.minAppVersion = '1.0.0',
    this.packageSizeBytes = 0,
    this.sha256,
    this.metadata,
  });

  factory PluginManifest.fromJson(Map<String, dynamic> json) {
    return PluginManifest(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      version: json['version'] as String? ?? '0.0.0',
      developerId: json['developer_id'] as String? ?? '',
      developerName: json['developer_name'] as String? ?? json['author_name'] as String? ?? '',
      category: _parseCategory(json['category'] as String?),
      description: json['description'] as String? ?? '',
      capabilities: (json['capabilities'] as List<dynamic>?)
              ?.map((e) => _parseCapability(e.toString()))
              .whereType<PluginCapability>()
              .toList() ??
          const [],
      permissions: (json['permissions'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? const [],
      iconUrl: json['icon_url'] as String?,
      bannerUrl: json['banner_url'] as String?,
      demoVideoUrl: json['demo_video_url'] as String?,
      minAppVersion: json['min_app_version'] as String? ?? '1.0.0',
      packageSizeBytes: json['package_size_bytes'] as int? ?? 0,
      sha256: json['sha256'] as String?,
      metadata: json['metadata'] as Map<String, dynamic>?,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'version': version,
        'developer_id': developerId,
        'developer_name': developerName,
        'category': category.databaseKey,
        'description': description,
        'capabilities': capabilities.map((c) => c.name).toList(),
        'permissions': permissions,
        'icon_url': iconUrl,
        'banner_url': bannerUrl,
        'demo_video_url': demoVideoUrl,
        'min_app_version': minAppVersion,
        'package_size_bytes': packageSizeBytes,
        'sha256': sha256,
        'metadata': metadata,
      };

  static PluginCategory _parseCategory(String? value) {
    switch (value?.toLowerCase()) {
      case 'themes':
        return PluginCategory.themes;
      case 'animations':
        return PluginCategory.animations;
      case 'audio':
        return PluginCategory.audio;
      case 'player':
        return PluginCategory.player;
      case 'player_themes':
      case 'playerthemes':
        return PluginCategory.playerThemes;
      case 'backgrounds':
        return PluginCategory.backgrounds;
      case 'profile_cards':
      case 'profilecards':
      case 'listening_cards':
      case 'listeningcards':
        return PluginCategory.profileCards;
      case 'customization':
        return PluginCategory.customization;
      case 'social':
        return PluginCategory.social;
      case 'utilities':
      default:
        return PluginCategory.utilities;
    }
  }

  static PluginCapability? _parseCapability(String value) {
    switch (value) {
      case 'ui.theme':
      case 'uiTheme':
        return PluginCapability.uiTheme;
      case 'ui.home_widgets':
      case 'uiHomeWidgets':
        return PluginCapability.uiHomeWidgets;
      case 'ui.icons':
      case 'uiIcons':
        return PluginCapability.uiIcons;
      case 'audio.visualizer':
      case 'audioVisualizer':
        return PluginCapability.audioVisualizer;
      case 'player.extension':
      case 'playerExtension':
        return PluginCapability.playerExtension;
      case 'lyrics.provider':
      case 'lyricsProvider':
        return PluginCapability.lyricsProvider;
      case 'music.provider':
      case 'musicProvider':
        return PluginCapability.musicProvider;
      case 'social':
        return PluginCapability.social;
      case 'utility':
        return PluginCapability.utility;
      case 'notifications':
        return PluginCapability.notifications;
      case 'limited.storage':
      case 'limitedStorage':
        return PluginCapability.limitedStorage;
      case 'network':
        return PluginCapability.network;
      default:
        return null;
    }
  }
}

class PluginListing {
  final String id;
  final PluginManifest manifest;
  final PluginStatus status;
  final double averageRating;
  final int ratingCount;
  final int downloadCount;
  final DateTime? publishedAt;
  final DateTime? updatedAt;
  final bool isFeatured;
  final bool isInstalled;
  final String? installedVersion;

  const PluginListing({
    required this.id,
    required this.manifest,
    this.status = PluginStatus.published,
    this.averageRating = 0,
    this.ratingCount = 0,
    this.downloadCount = 0,
    this.publishedAt,
    this.updatedAt,
    this.isFeatured = false,
    this.isInstalled = false,
    this.installedVersion,
  });

  factory PluginListing.fromJson(Map<String, dynamic> json) {
    return PluginListing(
      id: json['id'] as String? ?? '',
      manifest: PluginManifest.fromJson(json['manifest'] as Map<String, dynamic>? ?? json),
      status: _parseStatus(json['status'] as String?),
      averageRating: (json['average_rating'] as num?)?.toDouble() ?? 0,
      ratingCount: json['rating_count'] as int? ?? 0,
      downloadCount: json['download_count'] as int? ?? 0,
      publishedAt: json['published_at'] != null ? DateTime.tryParse(json['published_at'] as String) : null,
      updatedAt: json['updated_at'] != null ? DateTime.tryParse(json['updated_at'] as String) : null,
      isFeatured: json['is_featured'] as bool? ?? false,
      isInstalled: json['is_installed'] as bool? ?? false,
      installedVersion: json['installed_version'] as String?,
    );
  }

  static PluginStatus _parseStatus(String? value) {
    switch (value) {
      case 'draft':
        return PluginStatus.draft;
      case 'submitted':
        return PluginStatus.submitted;
      case 'analyzing':
        return PluginStatus.analyzing;
      case 'pending_human_review':
        return PluginStatus.pendingHumanReview;
      case 'approved':
        return PluginStatus.approved;
      case 'rejected':
        return PluginStatus.rejected;
      case 'published':
        return PluginStatus.published;
      case 'suspended':
        return PluginStatus.suspended;
      case 'withdrawn':
        return PluginStatus.withdrawn;
      default:
        return PluginStatus.published;
    }
  }
}

class PluginReview {
  final String id;
  final String pluginId;
  final String userId;
  final String userName;
  final String? userAvatarUrl;
  final bool isDeveloper;
  final int rating; // 1-5
  final String? comment;
  final String versionUsed;
  final DateTime createdAt;
  final DateTime? updatedAt;
  final int helpfulCount;

  const PluginReview({
    required this.id,
    required this.pluginId,
    required this.userId,
    required this.userName,
    this.userAvatarUrl,
    this.isDeveloper = false,
    required this.rating,
    this.comment,
    required this.versionUsed,
    required this.createdAt,
    this.updatedAt,
    this.helpfulCount = 0,
  });

  factory PluginReview.fromJson(Map<String, dynamic> json) {
    return PluginReview(
      id: json['id'] as String? ?? '',
      pluginId: json['plugin_id'] as String? ?? '',
      userId: json['user_id'] as String? ?? '',
      userName: json['user_name'] as String? ?? 'Usuario',
      userAvatarUrl: json['user_avatar_url'] as String?,
      isDeveloper: json['is_developer'] as bool? ?? false,
      rating: json['rating'] as int? ?? 0,
      comment: json['comment'] as String?,
      versionUsed: json['version_used'] as String? ?? '',
      createdAt: DateTime.tryParse(json['created_at'] as String? ?? '') ?? DateTime.now(),
      updatedAt: json['updated_at'] != null ? DateTime.tryParse(json['updated_at'] as String) : null,
      helpfulCount: json['helpful_count'] as int? ?? 0,
    );
  }
}

class DeveloperProfile {
  final String id;
  final String userId;
  final String publicName;
  final String? username;
  final String? bio;
  final String? avatarUrl;
  final String? bannerUrl;
  final DateTime joinedAt;
  final int pluginCount;
  final double averageRating;
  final bool isVerified;

  const DeveloperProfile({
    required this.id,
    required this.userId,
    required this.publicName,
    this.username,
    this.bio,
    this.avatarUrl,
    this.bannerUrl,
    required this.joinedAt,
    this.pluginCount = 0,
    this.averageRating = 0,
    this.isVerified = false,
  });

  factory DeveloperProfile.fromJson(Map<String, dynamic> json) {
    return DeveloperProfile(
      id: json['id'] as String? ?? '',
      userId: json['user_id'] as String? ?? '',
      publicName: json['public_name'] as String? ?? '',
      username: json['username'] as String?,
      bio: json['bio'] as String?,
      avatarUrl: json['avatar_url'] as String?,
      bannerUrl: json['banner_url'] as String?,
      joinedAt: DateTime.tryParse(json['joined_at'] as String? ?? '') ?? DateTime.now(),
      pluginCount: json['plugin_count'] as int? ?? 0,
      averageRating: (json['average_rating'] as num?)?.toDouble() ?? 0,
      isVerified: json['is_verified'] as bool? ?? false,
    );
  }
}

class SecurityScanResult {
  final String id;
  final String pluginVersionId;
  final RiskLevel riskLevel;
  final double confidence;
  final List<String> findings;
  final List<String> recommendations;
  final bool requiresHumanReview;
  final DateTime scannedAt;
  final String? modelUsed;

  const SecurityScanResult({
    required this.id,
    required this.pluginVersionId,
    required this.riskLevel,
    this.confidence = 0,
    this.findings = const [],
    this.recommendations = const [],
    this.requiresHumanReview = false,
    required this.scannedAt,
    this.modelUsed,
  });

  factory SecurityScanResult.fromJson(Map<String, dynamic> json) {
    return SecurityScanResult(
      id: json['id'] as String? ?? '',
      pluginVersionId: json['plugin_version_id'] as String? ?? '',
      riskLevel: _parseRisk(json['risk_level'] as String?),
      confidence: (json['confidence'] as num?)?.toDouble() ?? 0,
      findings: (json['findings'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? const [],
      recommendations: (json['recommendations'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? const [],
      requiresHumanReview: json['requires_human_review'] as bool? ?? false,
      scannedAt: DateTime.tryParse(json['scanned_at'] as String? ?? '') ?? DateTime.now(),
      modelUsed: json['model_used'] as String?,
    );
  }

  static RiskLevel _parseRisk(String? value) {
    switch (value) {
      case 'low':
        return RiskLevel.low;
      case 'moderate':
        return RiskLevel.moderate;
      case 'high':
        return RiskLevel.high;
      case 'critical':
        return RiskLevel.critical;
      default:
        return RiskLevel.moderate;
    }
  }
}
