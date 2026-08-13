import 'package:flutter/material.dart';
import 'package:flutter_contacts/flutter_contacts.dart';

import '../constants/labels.dart';
import '../models/emergency_contact.dart';
import '../services/settings_service.dart';

/// Reusable editor for the list of emergency contacts. Persists to
/// [SettingsService.emergencyContacts] on every change and reports — via
/// [onChanged] — whether at least one valid phone number is present (used by the
/// onboarding screen to enable its Continue button).
class ContactsEditor extends StatefulWidget {
  final ValueChanged<bool>? onChanged;
  const ContactsEditor({super.key, this.onChanged});

  @override
  State<ContactsEditor> createState() => _ContactsEditorState();
}

class _Ctrls {
  final TextEditingController name;
  final TextEditingController phone;
  _Ctrls(EmergencyContact c)
      : name = TextEditingController(text: c.name),
        phone = TextEditingController(text: c.phone);
  void dispose() {
    name.dispose();
    phone.dispose();
  }
}

class _ContactsEditorState extends State<ContactsEditor> {
  final SettingsService s = SettingsService.instance;
  late List<_Ctrls> _items;

  static const _purple = Color(0xFF8B5CF6);
  static const _pink = Color(0xFFE879F9);
  static const _text = Color(0xFFF0EAFF);

  @override
  void initState() {
    super.initState();
    final saved = s.emergencyContacts;
    _items = saved.isEmpty
        ? [_Ctrls(const EmergencyContact(name: '', phone: ''))]
        : saved.map((c) => _Ctrls(c)).toList();
    WidgetsBinding.instance.addPostFrameCallback((_) => _notify());
  }

  @override
  void dispose() {
    for (final c in _items) {
      c.dispose();
    }
    super.dispose();
  }

  void _notify() =>
      widget.onChanged?.call(_items.any((c) => c.phone.text.trim().isNotEmpty));

  void _save() {
    s.emergencyContacts = _items
        .map((c) => EmergencyContact(
            name: c.name.text.trim(), phone: c.phone.text.trim()))
        .where((c) => c.phone.isNotEmpty)
        .toList();
    _notify();
  }

  void _add() {
    setState(() => _items.add(_Ctrls(const EmergencyContact(name: '', phone: ''))));
  }

  void _remove(int i) {
    setState(() {
      _items[i].dispose();
      _items.removeAt(i);
      if (_items.isEmpty) {
        _items.add(_Ctrls(const EmergencyContact(name: '', phone: '')));
      }
    });
    _save();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (int i = 0; i < _items.length; i++) _row(i),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            onPressed: _add,
            icon: const Icon(Icons.add, color: _pink),
            label: Text(pick(lblAddContact, s.lang),
                style: const TextStyle(color: _pink)),
          ),
        ),
      ],
    );
  }

  Widget _row(int i) {
    final c = _items[i];
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0x0DE879F9),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0x33E879F9)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('${pick(lblContact, s.lang)} ${i + 1}',
                  style: const TextStyle(
                      color: Color(0xBFF0EAFF), fontWeight: FontWeight.w600)),
              GestureDetector(
                onTap: () => _remove(i),
                child: const Icon(Icons.delete_outline,
                    color: Color(0xFFEF4444), size: 22),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _field(pick(lblNameOptional, s.lang), c.name, TextInputType.text,
              pick(lblNameHint, s.lang)),
          const SizedBox(height: 12),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              onPressed: () => _pickFromContacts(i),
              icon: const Icon(Icons.contacts_outlined, color: _pink, size: 18),
              label: Text(pick(lblPickFromContacts, s.lang),
                  style: const TextStyle(color: _pink)),
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Color(0x4DE879F9)),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(pick(lblOrEnterManually, s.lang),
              style: const TextStyle(color: Color(0x66F0EAFF), fontSize: 12)),
          const SizedBox(height: 6),
          _field(pick(lblPhoneNumber, s.lang), c.phone, TextInputType.phone,
              '+1 234 567 8900'),
        ],
      ),
    );
  }

  /// Open the device address book, let the user pick a contact, and fill the
  /// row's phone (and name, if still blank). Falls back gracefully on denial /
  /// cancel; the manual phone field stays fully usable either way.
  Future<void> _pickFromContacts(int i) async {
    bool granted;
    try {
      granted = await FlutterContacts.requestPermission(readonly: true);
    } catch (_) {
      granted = false;
    }
    if (!granted) {
      _toast(pick(lblContactsPermissionDenied, s.lang));
      return;
    }
    Contact? picked;
    try {
      picked = await FlutterContacts.openExternalPick();
    } catch (_) {
      picked = null;
    }
    if (picked == null) return; // user cancelled the picker

    // openExternalPick() returns only id + display name; fetch full properties
    // to read the phone number(s).
    Contact? full;
    try {
      full = await FlutterContacts.getContact(picked.id, withProperties: true);
    } catch (_) {
      full = null;
    }
    final contact = full ?? picked;
    final phones = contact.phones;
    if (phones.isEmpty) {
      _toast(pick(lblNoNumberForContact, s.lang));
      return;
    }

    String? number;
    if (phones.length == 1) {
      number = phones.first.number;
    } else {
      number = await _chooseNumber(phones);
      if (number == null) return; // dismissed the number chooser
    }

    final name = contact.displayName.trim();
    if (!mounted) return;
    setState(() {
      _items[i].phone.text = number!.trim();
      if (_items[i].name.text.trim().isEmpty && name.isNotEmpty) {
        _items[i].name.text = name;
      }
    });
    _save();
  }

  /// Let the user choose which number when a contact has several.
  Future<String?> _chooseNumber(List<Phone> phones) {
    if (!mounted) return Future.value(null);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1430),
        title: Text(pick(lblChooseNumber, s.lang),
            style: const TextStyle(color: _text)),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final p in phones)
                ListTile(
                  title:
                      Text(p.number, style: const TextStyle(color: _text)),
                  subtitle: p.label.name.isEmpty
                      ? null
                      : Text(p.label.name,
                          style: const TextStyle(color: Color(0x99F0EAFF))),
                  onTap: () => Navigator.of(ctx).pop(p.number),
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Widget _field(String label, TextEditingController ctrl, TextInputType kb,
      String hint) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: const TextStyle(color: Color(0xBFF0EAFF), fontSize: 13)),
        const SizedBox(height: 8),
        TextField(
          controller: ctrl,
          keyboardType: kb,
          style: const TextStyle(color: _text),
          onChanged: (_) => _save(),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(color: Color(0x66F0EAFF)),
            filled: true,
            fillColor: const Color(0x1A8B5CF6),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: const BorderSide(color: Color(0x4D8B5CF6)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: const BorderSide(color: _purple),
            ),
          ),
        ),
      ],
    );
  }
}
