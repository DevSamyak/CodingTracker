import 'package:flutter/material.dart';

/// Matches the backend's `PlatformId` literal and Krono's `PlatformId` type.
enum PlatformId {
  codeforces,
  leetcode,
  codechef,
  atcoder,
  geeksforgeeks,
  topcoder,
  hackerrank;

  static PlatformId? tryParse(String? value) {
    for (final p in PlatformId.values) {
      if (p.name == value) return p;
    }
    return null;
  }

  /// GeeksforGeeks and HackerRank have no rating, only a solved count.
  bool get isSolvedOnly =>
      this == PlatformId.geeksforgeeks || this == PlatformId.hackerrank;
}

class PlatformInfo {
  const PlatformInfo({
    required this.id,
    required this.name,
    required this.icon,
    required this.color,
    required this.baseUrl,
  });

  final PlatformId id;
  final String name;
  final IconData icon;
  final Color color;
  final String baseUrl;
}

/// Port of `PLATFORMS` from src/types/platform.ts.
class Platforms {
  const Platforms._();

  static final Map<PlatformId, PlatformInfo> _info = {
    PlatformId.codeforces: PlatformInfo(
      id: PlatformId.codeforces,
      name: 'Codeforces',
      icon: Icons.data_object_rounded,
      color: const Color(0xFF1F8DD6),
      baseUrl: 'https://codeforces.com',
    ),
    PlatformId.leetcode: PlatformInfo(
      id: PlatformId.leetcode,
      name: 'LeetCode',
      icon: Icons.code_rounded,
      color: const Color(0xFFFFA116),
      baseUrl: 'https://leetcode.com',
    ),
    PlatformId.codechef: PlatformInfo(
      id: PlatformId.codechef,
      name: 'CodeChef',
      icon: Icons.restaurant_rounded,
      color: const Color(0xFF5B4638),
      baseUrl: 'https://www.codechef.com',
    ),
    PlatformId.atcoder: PlatformInfo(
      id: PlatformId.atcoder,
      name: 'AtCoder',
      icon: Icons.abc_rounded,
      color: const Color(0xFFFFFFFF),
      baseUrl: 'https://atcoder.jp',
    ),
    PlatformId.geeksforgeeks: PlatformInfo(
      id: PlatformId.geeksforgeeks,
      name: 'GeeksforGeeks',
      icon: Icons.integration_instructions_outlined,
      color: const Color(0xFF2F8D46),
      baseUrl: 'https://geeksforgeeks.org',
    ),
    PlatformId.topcoder: PlatformInfo(
      id: PlatformId.topcoder,
      name: 'TopCoder',
      icon: Icons.data_array_rounded,
      color: const Color(0xFFF91216),
      baseUrl: 'https://topcoder.com',
    ),
    PlatformId.hackerrank: PlatformInfo(
      id: PlatformId.hackerrank,
      name: 'HackerRank',
      icon: Icons.data_object_rounded,
      color: const Color(0xFF2EC866),
      baseUrl: 'https://hackerrank.com',
    ),
  };

  static PlatformInfo of(PlatformId id) => _info[id]!;

  static Iterable<PlatformInfo> get all => PlatformId.values.map(of);

  /// Brand colour that stays visible on the current surface. Krono's AtCoder
  /// colour is pure white, so it flips to near-black in light mode.
  static Color visibleColor(PlatformId id, bool isDark) {
    if (id == PlatformId.atcoder) {
      return isDark ? const Color(0xFFFFFFFF) : const Color(0xFF181A20);
    }
    return of(id).color;
  }
}

/// Colours for the gradient-less profile cards (ProfileCard.tsx `getPlatformCardStyle`).
class ProfileCardStyle {
  const ProfileCardStyle({required this.bg, required this.pillBg});

  final Color bg;
  final Color pillBg;

  static const Color _pill = Color.fromRGBO(255, 255, 255, 0.2);

  static ProfileCardStyle of(PlatformId id) {
    switch (id) {
      case PlatformId.codeforces:
        return const ProfileCardStyle(bg: Color(0xFF1D4ED8), pillBg: _pill);
      case PlatformId.leetcode:
        return const ProfileCardStyle(bg: Color(0xFFD97706), pillBg: _pill);
      case PlatformId.codechef:
        return const ProfileCardStyle(bg: Color(0xFF9A3412), pillBg: _pill);
      case PlatformId.atcoder:
        return const ProfileCardStyle(
          bg: Color(0xFF1E293B),
          pillBg: Color.fromRGBO(255, 255, 255, 0.16),
        );
      case PlatformId.geeksforgeeks:
        return const ProfileCardStyle(bg: Color(0xFF059669), pillBg: _pill);
      case PlatformId.hackerrank:
        return const ProfileCardStyle(bg: Color(0xFF0D9488), pillBg: _pill);
      case PlatformId.topcoder:
        return const ProfileCardStyle(bg: Color(0xFF4F46E5), pillBg: _pill);
    }
  }
}
