import 'dart:io';

class PinterestPin {
  final String id;
  final String thumbUrl;
  final String origUrl;
  final String title;
  final double aspectRatio;

  /// Permanent local file path on the phone so favorited / used pins
  /// display, preview, and insert into designs 100% offline without internet!
  final String? localPath;

  const PinterestPin({
    required this.id,
    required this.thumbUrl,
    required this.origUrl,
    required this.title,
    this.aspectRatio = 0.75,
    this.localPath,
  });

  bool get hasOfflineFile {
    final p = localPath;
    if (p == null || p.isEmpty) return false;
    try {
      final f = File(p);
      return f.existsSync() && f.lengthSync() > 512;
    } catch (_) {
      return false;
    }
  }

  PinterestPin copyWith({
    String? id,
    String? thumbUrl,
    String? origUrl,
    String? title,
    double? aspectRatio,
    String? localPath,
    bool clearLocalPath = false,
  }) =>
      PinterestPin(
        id: id ?? this.id,
        thumbUrl: thumbUrl ?? this.thumbUrl,
        origUrl: origUrl ?? this.origUrl,
        title: title ?? this.title,
        aspectRatio: aspectRatio ?? this.aspectRatio,
        localPath: clearLocalPath ? null : (localPath ?? this.localPath),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'thumbUrl': thumbUrl,
        'origUrl': origUrl,
        'title': title,
        'aspectRatio': aspectRatio,
        if (localPath != null && localPath!.isNotEmpty) 'localPath': localPath,
      };

  factory PinterestPin.fromJson(Map<String, dynamic> json) => PinterestPin(
        id: (json['id'] ?? '').toString(),
        thumbUrl: (json['thumbUrl'] ?? json['thumb'] ?? '').toString(),
        origUrl: (json['origUrl'] ?? json['orig'] ?? '').toString(),
        title: (json['title'] ?? '').toString(),
        aspectRatio: ((json['aspectRatio'] as num?)?.toDouble() ?? 0.75)
            .clamp(0.35, 2.5),
        localPath: json['localPath']?.toString(),
      );
}

class PinterestSearchResult {
  final List<PinterestPin> pins;
  final String? nextBookmark;
  final String? error;
  final String? translatedQuery;

  const PinterestSearchResult({
    required this.pins,
    this.nextBookmark,
    this.error,
    this.translatedQuery,
  });
}
