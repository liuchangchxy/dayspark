import 'dart:async';

import 'package:dayspark/domain/sync/exponential_backoff.dart';
import 'package:dayspark/domain/sync/sse_listener.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ExponentialBackoff', () {
    test('doubles delays from 1s and clamps at 60s', () {
      final backoff = ExponentialBackoff();
      final sequence = List<int>.generate(9, (_) => backoff.nextDelay());
      expect(sequence, [1, 2, 4, 8, 16, 32, 60, 60, 60]);
      expect(backoff.currentSeconds, 60);
    });

    test('reset restores the initial delay', () {
      final backoff = ExponentialBackoff();
      expect(backoff.nextDelay(), 1);
      expect(backoff.nextDelay(), 2);
      expect(backoff.nextDelay(), 4);
      backoff.reset();
      expect(backoff.currentSeconds, 1);
      expect(backoff.nextDuration(), const Duration(seconds: 1));
      expect(backoff.nextDuration(), const Duration(seconds: 2));
    });

    test('supports custom bounds', () {
      final backoff = ExponentialBackoff(initialSeconds: 2, maxSeconds: 5);
      expect(backoff.nextDelay(), 2);
      expect(backoff.nextDelay(), 4);
      expect(backoff.nextDelay(), 5);
      expect(backoff.nextDelay(), 5);
      backoff.reset();
      expect(backoff.nextDelay(), 2);
    });
  });

  group('SseListener backoff lifecycle', () {
    test('reconnects after 1s, resets on cursor, and cancels on stop', () async {
      var opens = 0;
      StreamController<int>? current;
      final received = <int>[];

      final listener = SseListener(
        open: () {
          opens++;
          current = StreamController<int>();
          return current!.stream;
        },
        onCursor: received.add,
      );

      listener.start();
      expect(opens, 1);

      // Receive a signal, then close the stream -> should reconnect after 1s.
      current!.add(10);
      await current!.close();
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(opens, 1, reason: 'must wait for the 1s backoff window');

      await Future<void>.delayed(const Duration(milliseconds: 1000));
      expect(opens, 2);
      expect(received, [10]);

      // Close again, then stop before the timer fires -> no further reconnect.
      await current!.close();
      await listener.stop();
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      expect(opens, 2, reason: 'stop() must cancel pending reconnect timer');
    });
  });
}
