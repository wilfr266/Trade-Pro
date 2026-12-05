/// Classement des commandes, identique à la vue `public.v_orders_board`.
enum OrderStatus { pending, confirmed, ready, delivered, cancelled }

enum OrderBucket { today, late, upcoming, delivered, cancelled }

OrderBucket classifyOrder({
  required OrderStatus status,
  required DateTime? dueDate,
  required DateTime today,
}) {
  switch (status) {
    case OrderStatus.delivered:
      return OrderBucket.delivered;
    case OrderStatus.cancelled:
      return OrderBucket.cancelled;
    case OrderStatus.pending || OrderStatus.confirmed || OrderStatus.ready:
      if (dueDate == null) return OrderBucket.upcoming;
      final due = DateTime(dueDate.year, dueDate.month, dueDate.day);
      final day = DateTime(today.year, today.month, today.day);
      if (due.isBefore(day)) return OrderBucket.late;
      if (due.isAtSameMomentAs(day)) return OrderBucket.today;
      return OrderBucket.upcoming;
  }
}
