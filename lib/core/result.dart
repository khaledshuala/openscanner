/// Unified result/error contract used by every service.
///
/// Every failure maps to `{ success: false, errorCode, message, debugContext }`.
library;

enum ErrorCode {
  scannerUnavailable('ERR_SCANNER_UNAVAILABLE'),
  scanCancelled('ERR_SCAN_CANCELLED'),
  imageDecode('ERR_IMAGE_DECODE'),
  storageIo('ERR_STORAGE_IO'),
  metaCorrupt('ERR_META_CORRUPT'),
  exportFailed('ERR_EXPORT_FAILED'),
  shareFailed('ERR_SHARE_FAILED'),
  printFailed('ERR_PRINT_FAILED'),
  notFound('ERR_NOT_FOUND'),
  networkTimeout('ERR_NETWORK_TIMEOUT'),
  ocrFailed('ERR_OCR_FAILED'),
  signatureInvalid('ERR_SIGNATURE_INVALID'),
  formFillFailed('ERR_FORM_FILL_FAILED');

  const ErrorCode(this.code);
  final String code;
}

class AppError {
  const AppError(this.errorCode, this.message, [this.debugContext = const {}]);

  final ErrorCode errorCode;

  /// User friendly (Arabic) message.
  final String message;
  final Map<String, Object?> debugContext;

  Map<String, Object?> toJson() => {
        'success': false,
        'errorCode': errorCode.code,
        'message': message,
        'debugContext': debugContext,
      };

  @override
  String toString() => 'AppError(${errorCode.code}: $message, $debugContext)';
}

sealed class Result<T> {
  const Result();

  bool get isOk => this is Ok<T>;

  T? get valueOrNull => switch (this) {
        Ok<T>(:final value) => value,
        Err<T>() => null,
      };

  AppError? get errorOrNull => switch (this) {
        Ok<T>() => null,
        Err<T>(:final error) => error,
      };
}

final class Ok<T> extends Result<T> {
  const Ok(this.value);
  final T value;
}

final class Err<T> extends Result<T> {
  const Err(this.error);
  final AppError error;
}

/// Runs [body] and converts any thrown error into an [Err] with [code].
Future<Result<T>> guard<T>(
  ErrorCode code,
  String message,
  Future<T> Function() body, {
  Map<String, Object?> context = const {},
}) async {
  try {
    return Ok(await body());
  } on AppErrorException catch (e) {
    return Err(e.error);
  } catch (e, st) {
    return Err(AppError(code, message, {
      ...context,
      'exception': e.toString(),
      'stack': st.toString().split('\n').take(6).join('\n'),
    }));
  }
}

/// Lets deep code abort with a precise [AppError].
class AppErrorException implements Exception {
  const AppErrorException(this.error);
  final AppError error;
  @override
  String toString() => error.toString();
}
