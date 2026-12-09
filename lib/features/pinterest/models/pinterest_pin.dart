class PinterestPin {
  final String id;
  final String thumbUrl;
  final String origUrl;
  final String title;
  final double aspectRatio;

  const PinterestPin({
    required this.id,
    required this.thumbUrl,
    required this.origUrl,
    required this.title,
    this.aspectRatio = 0.75,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'thumbUrl': thumbUrl,
        'origUrl': origUrl,
        'title': title,
        'aspectRatio': aspectRatio,
      };

  factory PinterestPin.fromJson(Map<String, dynamic> json) => PinterestPin(
        id: (json['id'] ?? '').toString(),
        thumbUrl: (json['thumbUrl'] ?? json['thumb'] ?? '').toString(),
        origUrl: (json['origUrl'] ?? json['orig'] ?? '').toString(),
        title: (json['title'] ?? '').toString(),
        aspectRatio: ((json['aspectRatio'] as num?)?.toDouble() ?? 0.75)
            .clamp(0.35, 2.5),
      );
}

class PinterestSearchResult {
  final List<PinterestPin> pins;
  final String? nextBookmark;
  final String? error;

  const PinterestSearchResult({
    required this.pins,
    this.nextBookmark,
    this.error,
  });
}
