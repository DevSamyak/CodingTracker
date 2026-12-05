class Potd {
  const Potd({
    required this.platform,
    required this.title,
    required this.url,
    required this.difficulty,
    required this.date,
  });

  final String platform; // "leetcode" | "geeksforgeeks"
  final String title;
  final String url;
  final String difficulty; // Easy | Medium | Hard | Unknown | Click to Solve
  final String date;

  factory Potd.fromJson(Map<String, dynamic> json) => Potd(
        platform: json['platform']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        url: json['url']?.toString() ?? '',
        difficulty: json['difficulty']?.toString() ?? 'Unknown',
        date: json['date']?.toString() ?? '',
      );

  Map<String, dynamic> toJson() => {
        'platform': platform,
        'title': title,
        'url': url,
        'difficulty': difficulty,
        'date': date,
      };
}

class PotdResponse {
  const PotdResponse({this.leetcode, this.gfg});

  final Potd? leetcode;
  final Potd? gfg;

  factory PotdResponse.fromJson(Map<String, dynamic> json) => PotdResponse(
        leetcode: json['leetcode'] is Map<String, dynamic>
            ? Potd.fromJson(json['leetcode'] as Map<String, dynamic>)
            : null,
        gfg: json['gfg'] is Map<String, dynamic>
            ? Potd.fromJson(json['gfg'] as Map<String, dynamic>)
            : null,
      );
}
