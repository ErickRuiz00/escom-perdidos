import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

class Formatters {
  Formatters._();

  static final _date = DateFormat("d 'de' MMMM, y", 'es_MX');
  static final _dateTime = DateFormat("d MMM y, HH:mm", 'es_MX');

  static String date(DateTime value) => _date.format(value);
  static String dateTime(DateTime value) => _dateTime.format(value);

  /// "hace 5 min", "hace 2 días", etc.
  static String relative(DateTime value, {DateTime? now}) {
    final diff = (now ?? DateTime.now()).difference(value);
    if (diff.inMinutes < 1) return 'justo ahora';
    if (diff.inHours < 1) return 'hace ${diff.inMinutes} min';
    if (diff.inDays < 1) return 'hace ${diff.inHours} h';
    if (diff.inDays == 1) return 'ayer';
    if (diff.inDays < 7) return 'hace ${diff.inDays} días';
    return date(value);
  }
}

/// Retrasa una acción hasta que el usuario deja de escribir (búsqueda en vivo).
class Debouncer {
  Debouncer({this.delay = const Duration(milliseconds: 300)});

  final Duration delay;
  Timer? _timer;

  void call(VoidCallback action) {
    _timer?.cancel();
    _timer = Timer(delay, action);
  }

  void dispose() => _timer?.cancel();
}
