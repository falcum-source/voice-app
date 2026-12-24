// Reporting someone or a message: pick why from a list (or "Something else" and say what), add more words if you like,
// and add screenshots. The server keeps the list's labels too (REPORT_CATEGORIES in moderation.mjs).
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../pictures.dart';
import 'small_picture.dart';
import 'theme.dart';

/// A reason to report someone: its key (as the server knows it), what the list says, and a line under it.
typedef ReportReason = ({String key, String label, String hint});

const List<ReportReason> reportReasons = [
  (key: 'harassment', label: 'Harassment or bullying', hint: 'Insulting, picking on or ganging up on someone'),
  (key: 'hate', label: 'Hate speech or discrimination', hint: 'Attacking people for who they are'),
  (key: 'threats', label: 'Threats or violence', hint: 'Threatening to hurt someone, or showing violence'),
  (key: 'sexual', label: 'Sexual content', hint: 'Sexual messages or pictures'),
  (key: 'child', label: 'A child may be at risk', hint: 'Someone targeting or exploiting a child'),
  (key: 'selfharm', label: 'Self-harm or suicide', hint: 'Someone may hurt themselves'),
  (key: 'spam', label: 'Spam or scams', hint: 'Advertising, phishing links, fake giveaways'),
  (key: 'impersonation', label: 'Pretending to be someone else', hint: 'A fake account of a person or of Destinova'),
  (key: 'other', label: 'Something else', hint: 'Tell us what happened'),
];

const maxReportScreenshots = 5; // what the server takes

/// What the reporter filled in.
class ReportDraft {
  ReportDraft(this.category, this.details, this.screenshots);
  final String category;
  final String details;
  final List<Uint8List> screenshots;

  /// Sends the screenshots to the report the server made. Returns how many couldn't be sent.
  Future<int> sendScreenshots(Api api, String reportId) async {
    var failed = 0;
    for (final picture in screenshots) {
      try {
        await api.reportScreenshot(reportId, picture);
      } catch (_) {
        failed++;
      }
    }
    return failed;
  }
}

/// Asks why someone (or their message) is being reported. Null when cancelled.
Future<ReportDraft?> askReport(BuildContext context, {required String title}) =>
    showAppDialog<ReportDraft>(context: context, builder: (_) => _ReportDialog(title));

class _ReportDialog extends StatefulWidget {
  const _ReportDialog(this.title);
  final String title;

  @override
  State<_ReportDialog> createState() => _ReportDialogState();
}

class _ReportDialogState extends State<_ReportDialog> {
  String? category;
  final details = TextEditingController();
  final screenshots = <Uint8List>[];
  bool adding = false;

  bool get _ready => category != null && (category != 'other' || details.text.trim().length >= 3);

  @override
  void initState() {
    super.initState();
    details.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    details.dispose();
    super.dispose();
  }

  Future<void> _addScreenshots() async {
    final room = maxReportScreenshots - screenshots.length;
    if (room <= 0) return;
    List<XFile> files;
    try {
      final picker = ImagePicker();
      files = room == 1
          ? [?await picker.pickImage(source: ImageSource.gallery, maxWidth: 2560, maxHeight: 2560, imageQuality: 90)]
          : await picker.pickMultiImage(limit: room, maxWidth: 2560, maxHeight: 2560, imageQuality: 90);
    } catch (_) {
      if (mounted) showError(context, 'Couldn’t open your pictures.');
      return;
    }
    if (files.isEmpty || !mounted) return;
    setState(() => adding = true);
    for (final file in files.take(room)) {
      try {
        final picture = await preparePicture(await readPicture(file) ?? (throw pictureTooBig()));
        if (!mounted) return;
        setState(() => screenshots.add(picture.bytes));
      } catch (e) {
        if (mounted) showError(context, e);
      }
    }
    if (mounted) setState(() => adding = false);
  }

  @override
  Widget build(BuildContext context) {
    final other = category == 'other';
    return AlertDialog(
      title: Text(widget.title),
      contentPadding: const EdgeInsets.fromLTRB(12, 16, 12, 0),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12),
                child: Text('Why are you reporting this?', style: TextStyle(color: mutedText)),
              ),
              const SizedBox(height: 4),
              for (final reason in reportReasons)
                ListTile(
                  dense: true,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  selected: category == reason.key,
                  leading: Icon(category == reason.key ? Icons.radio_button_checked : Icons.radio_button_unchecked),
                  title: Text(reason.label),
                  subtitle: Text(reason.hint, style: const TextStyle(color: mutedText, fontSize: 12)),
                  onTap: () => setState(() => category = reason.key),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: TextField(
                  controller: details,
                  minLines: other ? 3 : 1,
                  maxLines: 5,
                  maxLength: 900,
                  autofocus: false,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    labelText: other ? 'What happened?' : 'Anything to add? (optional)',
                    alignLabelWithHint: true,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  'Screenshots help us understand what happened (up to $maxReportScreenshots).',
                  style: const TextStyle(color: mutedText, fontSize: 13),
                ),
              ),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final (i, picture) in screenshots.indexed)
                      Stack(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image(image: smallPicture(context, picture, 72), width: 72, height: 72, fit: BoxFit.cover),
                          ),
                          Positioned(
                            top: 2,
                            right: 2,
                            child: GestureDetector(
                              onTap: () => setState(() => screenshots.removeAt(i)),
                              child: Container(
                                padding: const EdgeInsets.all(2),
                                decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                                child: const Icon(Icons.close, size: 16, color: Colors.white),
                              ),
                            ),
                          ),
                        ],
                      ),
                    if (adding)
                      const SizedBox(width: 72, height: 72, child: Center(child: CircularProgressIndicator()))
                    else if (screenshots.length < maxReportScreenshots)
                      OutlinedButton.icon(
                        onPressed: _addScreenshots,
                        icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
                        label: Text(screenshots.isEmpty ? 'Add screenshots' : 'Add more'),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: danger),
          onPressed: _ready && !adding
              ? () => Navigator.pop(context, ReportDraft(category!, details.text.trim(), List.of(screenshots)))
              : null,
          child: const Text('Send report'),
        ),
      ],
    );
  }
}
