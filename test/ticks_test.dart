import 'package:al_malab/data/models.dart';
import 'package:al_malab/features/messages/chat_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  ChatMessage msg(int id, String sender, String at) => ChatMessage(id: id, senderId: sender, body: 'مرحبا', createdAt: at);
  final at = DateTime.utc(2026, 12, 18, 10);

  test('own messages: clock, then one, two and two green ticks', () {
    final m = msg(10, 'me', at.toIso8601String());
    expect(tickFor(msg(-1, 'me', at.toIso8601String()), me: 'me'), Tick.sending);
    expect(tickFor(msg(-1, 'me', at.toIso8601String()), me: 'me', failed: true), Tick.failed);
    expect(tickFor(m, me: 'me', direct: true), Tick.sent);
    expect(tickFor(m, me: 'me', direct: true, delivered: at.add(const Duration(seconds: 1))), Tick.delivered);
    expect(tickFor(m, me: 'me', direct: true, delivered: at, read: at.add(const Duration(minutes: 1))), Tick.read);
    // Read or delivered before this message was written: not yet for it.
    expect(tickFor(m, me: 'me', direct: true, read: at.subtract(const Duration(minutes: 1))), Tick.sent);
  });

  test("others' messages have no ticks; groups show one", () {
    expect(tickFor(msg(11, 'them', at.toIso8601String()), me: 'me', direct: true), isNull);
    expect(tickFor(msg(12, 'me', at.toIso8601String()), me: 'me', read: at.add(const Duration(hours: 1))), Tick.sent);
  });
}
