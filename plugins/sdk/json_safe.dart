extension IterableFirstOrNull<T> on Iterable<T> {
  T? get firstOrNull {
    final iterator = this.iterator;
    return iterator.moveNext() ? iterator.current : null;
  }
}

String? jsString(Object? value) {
  return value is String && value.trim().isNotEmpty ? value.trim() : null;
}

int? jsInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return value is String ? int.tryParse(value) : null;
}

Map<String, dynamic> jsMap(Object? value) {
  return value is Map<String, dynamic> ? value : const {};
}

String? jsImageUrl(Map<String, dynamic> urls, String a, String b, String c) {
  return jsString(urls[a]) ?? jsString(urls[b]) ?? jsString(urls[c]);
}
