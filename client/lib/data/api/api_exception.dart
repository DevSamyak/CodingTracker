/// Error surfaced to the UI. [message] is always safe to show to the user.
class ApiException implements Exception {
  const ApiException(this.message, {this.code, this.statusCode});

  final String message;

  /// Backend error code: `not_found`, `bad_request`, `upstream_error`, or a
  /// client-side one: `network`, `timeout`, `unknown`.
  final String? code;
  final int? statusCode;

  bool get isNotFound => code == 'not_found' || statusCode == 404;

  @override
  String toString() => 'ApiException($code, $statusCode): $message';
}
