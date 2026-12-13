import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/models/contest.dart';
import '../../data/models/platform.dart';

/// Opens [url] in the external browser / app. Fails silently (logs in debug).
Future<void> openUrl(String? url) async {
  if (url == null || url.isEmpty) return;
  try {
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  } catch (e) {
    if (kDebugMode) debugPrint('openUrl failed for $url: $e');
  }
}

String _calendarStamp(DateTime date) {
  final u = date.toUtc();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${u.year}${two(u.month)}${two(u.day)}T${two(u.hour)}${two(u.minute)}${two(u.second)}Z';
}

/// Opens Google Calendar with the contest pre-filled (port of utils/calendar.ts).
Future<void> addContestToCalendar(Contest contest) async {
  final platformName = Platforms.of(contest.platformId).name;
  final title = Uri.encodeComponent('[$platformName] ${contest.name}');
  final details = Uri.encodeComponent(
    'Coding contest on $platformName.\n\nContest Link: ${contest.url}\nTracked via Codly.',
  );
  final location = Uri.encodeComponent(contest.url);
  final dates =
      '${_calendarStamp(contest.startTime)}/${_calendarStamp(contest.endTime)}';

  await openUrl(
    'https://calendar.google.com/calendar/render?action=TEMPLATE'
    '&text=$title&dates=$dates&details=$details&location=$location',
  );
}
