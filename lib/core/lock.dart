import 'dart:async';

/// Serialises async critical sections (prevents races on meta.json).
class AsyncLock {
  Future<void> _tail = Future.value();

  Future<T> run<T>(Future<T> Function() body) {
    final completer = Completer<void>();
    final previous = _tail;
    _tail = completer.future;
    return previous.then((_) => body()).whenComplete(completer.complete);
  }
}
