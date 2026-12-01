import 'package:logging/logging.dart';
import 'package:senpwai/shared/log.dart';
import 'package:senpwai/shared/net/browser_transport/browser_transport.dart';
import 'package:senpwai/sources/shared/matcher/shared.dart';
import 'package:senpwai/sources/shared/shared.dart';

enum SourceMatchStatus { loading, matched, failed }

class SourceMatchState<T> {
  final SourceMatchStatus status;
  final T? result;
  final String? error;
  final bool noMatch;

  /// The source could not be reached right now, e.g. it needs the embedded
  /// browser and no UI is running, so retrying later may match.
  final bool retryable;

  const SourceMatchState._({
    required this.status,
    this.result,
    this.error,
    this.noMatch = false,
    this.retryable = false,
  });

  const SourceMatchState.loading() : this._(status: SourceMatchStatus.loading);

  const SourceMatchState.matched(T result)
    : this._(status: SourceMatchStatus.matched, result: result);

  const SourceMatchState.failed(
    String error, {
    bool noMatch = false,
    bool retryable = false,
  }) : this._(
         status: SourceMatchStatus.failed,
         error: error,
         noMatch: noMatch,
         retryable: retryable,
       );

  bool get isLoading => status == SourceMatchStatus.loading;
  bool get isMatched => status == SourceMatchStatus.matched;
  bool get isFailed => status == SourceMatchStatus.failed;
}

/// Resolves to the best-scoring result itself; callers plan with it directly.
Future<SourceMatchState<T>> resolveScoredSourceMatch<T>({
  required String sourceName,
  required Logger logger,
  required Future<List<SourceMatch<T>>> Function() loadMatches,
}) async {
  try {
    final matches = await loadMatches();
    if (matches.isEmpty || matches.first.score < Constants.minMatchScore) {
      return const SourceMatchState.failed('No match found', noMatch: true);
    }
    return SourceMatchState.matched(matches.first.result);
  } catch (error, stackTrace) {
    logger.warningWithMetadata(
      '$sourceName matching failed',
      metadata: {'error': error.toString(), 'stack': stackTrace.toString()},
    );
    return SourceMatchState.failed(
      error.toString(),
      retryable: error is BrowserUnavailableException,
    );
  }
}
