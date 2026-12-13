import 'package:flutter/material.dart';

/// Matches the backend's `PlatformId` literal and Krono's `PlatformId` type.
enum PlatformId {
  codeforces,
  leetcode,
  codechef,
  atcoder;

  static PlatformId? tryParse(String? value) {
    for (final p in PlatformId.values) {
      if (p.name == value) return p;
    }
    return null;
  }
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

  static const Map<PlatformId, PlatformInfo> _info = {
    PlatformId.codeforces: PlatformInfo(
      id: PlatformId.codeforces,
      name: 'Codeforces',
      icon: Icons.data_object_rounded,
      color: Color(0xFF1F8DD6),
      baseUrl: 'https://codeforces.com',
    ),
    PlatformId.leetcode: PlatformInfo(
      id: PlatformId.leetcode,
      name: 'LeetCode',
      icon: Icons.code_rounded,
      color: Color(0xFFFFA116),
      baseUrl: 'https://leetcode.com',
    ),
    PlatformId.codechef: PlatformInfo(
      id: PlatformId.codechef,
      name: 'CodeChef',
      icon: Icons.restaurant_rounded,
      color: Color(0xFF5B4638),
      baseUrl: 'https://www.codechef.com',
    ),
    PlatformId.atcoder: PlatformInfo(
      id: PlatformId.atcoder,
      name: 'AtCoder',
      icon: Icons.abc_rounded,
      color: Color(0xFFFFFFFF),
      baseUrl: 'https://atcoder.jp',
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
    }
  }
}
