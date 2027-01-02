enum CardSnapSlot { topLeft, topRight, bottomLeft, bottomRight, footer }

enum CardSlotDirection { horizontal, vertical }

CardSnapSlot cardSlot(
  Map<String, dynamic> settings,
  String key,
  CardSnapSlot fallback,
) {
  final slots = settings['cardSlots'];
  final saved = slots is Map ? slots[key] : null;
  return CardSnapSlot.values.where((item) => item.name == saved).firstOrNull ??
      fallback;
}

CardSlotDirection cardSlotDirection(
  Map<String, dynamic> settings,
  CardSnapSlot slot, {
  CardSlotDirection fallback = CardSlotDirection.horizontal,
}) {
  final directions = settings['cardSlotDirections'];
  final saved = directions is Map ? directions[slot.name] : null;
  return CardSlotDirection.values
          .where((item) => item.name == saved)
          .firstOrNull ??
      fallback;
}
