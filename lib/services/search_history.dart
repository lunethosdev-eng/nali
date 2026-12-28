import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nali/services/settings_service.dart';

/// Historial de búsqueda guardado solo en este dispositivo.
class SearchHistory extends ChangeNotifier {
  SearchHistory._();
  static final SearchHistory instance = SearchHistory._();

  static const _key = 'nali_recent_searches';
  static const _max = 12;

  List<String> _items = [];
  List<String> get items =>
      SettingsService.instance.searchHistory ? List.unmodifiable(_items) : const [];

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    _items = p.getStringList(_key) ?? [];
    notifyListeners();
  }

  Future<void> add(String query) async {
    final q = query.trim();
    if (q.length < 2 || !SettingsService.instance.searchHistory) return;
    await load();
    _items = [q, ..._items.where((e) => e.toLowerCase() != q.toLowerCase())]
        .take(_max)
        .toList();
    await _save();
  }

  Future<void> remove(String query) async {
    _items = _items.where((e) => e != query).toList();
    await _save();
  }

  Future<void> clear() async {
    _items = [];
    await _save();
  }

  Future<void> _save() async {
    notifyListeners();
    final p = await SharedPreferences.getInstance();
    await p.setStringList(_key, _items);
  }
}
