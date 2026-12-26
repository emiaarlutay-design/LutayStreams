import 'package:flutter/foundation.dart';

/// A tiny, dependency-free result type used at repository boundaries.
abstract class Result<T> {
  const Result();

  bool get isSuccess;
  bool get isFailure => !isSuccess;

  T get value;
  Object get error;

  R fold<R>({
    required R Function(T value) onSuccess,
    required R Function(Object error) onFailure,
  });

  R when<R>({
    required R Function(T value) success,
    required R Function(Object error, StackTrace stackTrace) failure,
  });
}

final class Success<T> extends Result<T> {
  const Success(this.value);

  @override
  final T value;

  @override
  bool get isSuccess => true;

  @override
  Object get error => StateError('Success has no error');

  @override
  R fold<R>({
    required R Function(T value) onSuccess,
    required R Function(Object error) onFailure,
  }) => onSuccess(value);

  @override
  R when<R>({
    required R Function(T value) success,
    required R Function(Object error, StackTrace stackTrace) failure,
  }) => success(value);
}

final class Failure<T> extends Result<T> {
  const Failure(this.error, [this.stackTrace]);

  @override
  final Object error;

  final StackTrace? stackTrace;

  @override
  bool get isSuccess => false;

  @override
  T get value => throw StateError('Failure has no value: $error');

  @override
  R fold<R>({
    required R Function(T value) onSuccess,
    required R Function(Object error) onFailure,
  }) => onFailure(error);

  @override
  R when<R>({
    required R Function(T value) success,
    required R Function(Object error, StackTrace stackTrace) failure,
  }) => failure(error, stackTrace ?? StackTrace.empty);
}

Future<Result<T>> guard<T>(Future<T> Function() operation) async {
  try {
    return Success<T>(await operation());
  } catch (error, stackTrace) {
    debugPrint('[Result] $error');
    return Failure<T>(error, stackTrace);
  }
}
