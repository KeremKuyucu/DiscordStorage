import 'package:flutter/material.dart';
import 'package:discord_storage/services/localization_service.dart';

/// Tek satırlık bir ad ister ve boşlukları kırpılmış olarak döndürür.
/// [takenNames] içindeki adlar kabul edilmez.
class NameDialog extends StatefulWidget {
  final String title;
  final String label;
  final String action;
  final String initialName;
  final Set<String> takenNames;

  const NameDialog({
    super.key,
    required this.title,
    required this.label,
    required this.action,
    this.initialName = '',
    this.takenNames = const {},
  });

  @override
  State<NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<NameDialog> {
  late final TextEditingController _controller;

  String get _name => _controller.text.trim();
  bool get _taken => widget.takenNames.contains(_name);

  @override
  void initState() {
    super.initState();
    final name = widget.initialName;
    final dot = name.lastIndexOf('.');
    // Yeniden adlandırırken uzantı seçili gelmez, yanlışlıkla silinmesin.
    _controller = TextEditingController.fromValue(
      TextEditingValue(
        text: name,
        selection: TextSelection(baseOffset: 0, extentOffset: dot > 0 ? dot : name.length),
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    if (_name.isNotEmpty && !_taken) Navigator.pop(context, _name);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 380,
        child: TextField(
          controller: _controller,
          autofocus: true,
          decoration: InputDecoration(
            labelText: widget.label,
            errorText: _taken ? Language.get('nameTaken') : null,
          ),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _submit(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(Language.get('cancel')),
        ),
        FilledButton(
          onPressed: _name.isEmpty || _taken ? null : _submit,
          child: Text(widget.action),
        ),
      ],
    );
  }
}
