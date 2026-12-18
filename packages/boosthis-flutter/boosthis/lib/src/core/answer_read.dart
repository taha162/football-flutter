import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// The kit's own refusal of an answer. [refusal] is `too-large` or `too-slow`;
/// the message is the kit's words, never the answer's.
class AnswerRefused implements Exception {
  AnswerRefused(this.refusal);
  final String refusal;

  @override
  String toString() => 'boosthis: answer refused ($refusal)';
}

/// Reading an answer from the Boosthis server — or from whatever answers at
/// the address this kit was configured with — without letting that answer
/// decide how much of the host app's memory or time it takes.
///
/// WHY THIS EXISTS. This kit runs inside somebody else's app. Joining a
/// response stream holds the whole answer before anyone can look at it, so an
/// answer that is huge (a proxy's error page, an endpoint configured to the
/// wrong place streaming a file) would take the app's memory with it — and
/// running out of memory is not something the kit can promise to contain. So
/// every read of an answer happens here: each piece is counted before it is
/// kept, and the read is abandoned (its connection closed) the moment the
/// count passes the ceiling, never after the whole answer is already held.
///
/// The read also has a clock: an answer still arriving at [deadline] is
/// abandoned the same way, so a reply trickling in a byte at a time cannot
/// keep reading in the background after the caller has moved on.
///
/// A refused answer is a failed exchange, never an error in the host: the
/// transport hands back the status with no body, exactly as it does for an
/// answer that is not JSON, and the caller asks again on its normal schedule.
class AnswerRead {
  AnswerRead._();

  /// The largest answer the kit will hold from one exchange, in bytes.
  static const int answerMaxBytes = 1048576;

  /// Read [resp]'s body under [maxBytes], finishing by [deadline]. Completes
  /// with an [AnswerRefused] error for an answer that is too large or too
  /// slow; a transport failure part-way completes with that error as it came.
  static Future<Uint8List> read(
    HttpClientResponse resp,
    DateTime deadline, {
    int maxBytes = answerMaxBytes,
  }) {
    // contentLength is -1 when the answer did not declare one.
    if (resp.contentLength > maxBytes) {
      abandon(resp);
      return Future<Uint8List>.error(AnswerRefused('too-large'));
    }
    final kept = BytesBuilder(copy: false);
    final done = Completer<Uint8List>();
    Timer? clock;
    StreamSubscription<List<int>>? sub;
    void refuse(String why) {
      if (done.isCompleted) return;
      clock?.cancel();
      done.completeError(AnswerRefused(why));
      // Cancelling closes the connection: nothing more of the answer is read.
      final open = sub;
      if (open != null) unawaited(open.cancel().catchError((Object _) {}));
    }

    sub = resp.listen(
      (piece) {
        if (done.isCompleted) return;
        if (kept.length + piece.length > maxBytes) {
          refuse('too-large');
          return;
        }
        kept.add(piece);
      },
      onError: (Object e, StackTrace st) {
        if (done.isCompleted) return;
        clock?.cancel();
        done.completeError(e, st);
      },
      onDone: () {
        if (done.isCompleted) return;
        clock?.cancel();
        done.complete(kept.takeBytes());
      },
      cancelOnError: true,
    );
    // A refusal that came before the subscription existed still closes it.
    if (done.isCompleted) unawaited(sub.cancel().catchError((Object _) {}));
    final left = deadline.difference(DateTime.now());
    clock = Timer(left.isNegative ? Duration.zero : left, () => refuse('too-slow'));
    return done.future;
  }

  /// Let an answer go unread: its connection is closed, nothing is held.
  static void abandon(HttpClientResponse resp) {
    try {
      unawaited(resp.listen(null).cancel().catchError((Object _) {}));
    } catch (_) {
      // already being read, or already gone — either way nothing is held
    }
  }
}
