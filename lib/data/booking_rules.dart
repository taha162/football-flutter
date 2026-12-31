/// Whether a booking is over and owes nobody anything, so either side can
/// delete it from its own records (the database decides again: migration 0070).
bool bookingRemovable({required String status, required String endsAt, String? expiresAt, String? depositStatus, DateTime? now}) {
  final at = now ?? DateTime.now();
  bool passed(String iso) => !DateTime.parse(iso).isAfter(at);
  // A deposit to give back, or one sent that nobody answered (it turns into one).
  if (depositStatus == 'refund_due' || (status == 'requested' && depositStatus == 'reported')) return false;
  return const ['rejected', 'cancelled', 'expired'].contains(status) || passed(endsAt) || (status == 'requested' && expiresAt != null && passed(expiresAt));
}
