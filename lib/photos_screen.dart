// Programmer: Mark Antonov
// Date: 12/03/2026
// description: grid of every photo; tap to take it off or put it back on the wall, hold to select several

import 'package:flutter/material.dart';

import 'photos.dart';

class PhotosScreen extends StatefulWidget {
  const PhotosScreen({super.key, required this.library, this.botName = ''});
  final PhotoLibrary library;
  final String botName;

  @override
  State<PhotosScreen> createState() => _PhotosScreenState();
}

class _PhotosScreenState extends State<PhotosScreen> {
  final Set<String> _selected = {};
  String _filter = 'all';

  PhotoLibrary get _lib => widget.library;
  bool get _selecting => _selected.isNotEmpty;

  List<PhotoItem> get _shown {
    final all = _lib.items.reversed.toList();
    return switch (_filter) {
      'on' => all.where((p) => !p.hidden).toList(),
      'off' => all.where((p) => p.hidden).toList(),
      _ => all,
    };
  }

  Future<void> _setHidden(Iterable<String> ids, bool hidden) async {
    await _lib.setHidden(ids, hidden);
    setState(_selected.clear);
  }

  Future<void> _deleteSelected() async {
    final n = _selected.length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Delete $n photo${n == 1 ? '' : 's'}?'),
        content: const Text('They are removed from the tablet for good. The sender is not told. '
            'To keep them but take them off the wall, use hide instead.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    await _lib.delete(_selected);
    setState(_selected.clear);
  }

  void _toggleSelect(String id) {
    setState(() => _selected.contains(id) ? _selected.remove(id) : _selected.add(id));
  }

  @override
  Widget build(BuildContext context) {
    final onWall = _lib.items.where((p) => !p.hidden).length;
    final shown = _shown;
    return Scaffold(
      appBar: AppBar(
        leading: _selecting
            ? IconButton(icon: const Icon(Icons.close), onPressed: () => setState(_selected.clear))
            : null,
        title: Text(_selecting
            ? '${_selected.length} selected'
            : 'Photos ($onWall of ${_lib.items.length} on the wall)'),
        actions: _selecting
            ? [
                IconButton(
                  tooltip: 'Put back on the wall',
                  icon: const Icon(Icons.visibility),
                  onPressed: () => _setHidden(_selected, false),
                ),
                IconButton(
                  tooltip: 'Take off the wall',
                  icon: const Icon(Icons.visibility_off),
                  onPressed: () => _setHidden(_selected, true),
                ),
                IconButton(
                  tooltip: 'Delete',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: _deleteSelected,
                ),
              ]
            : [
                PopupMenuButton<String>(
                  onSelected: (v) {
                    if (v == 'select') {
                      setState(() => _selected.addAll(shown.map((p) => p.id)));
                    } else {
                      _setHidden(_lib.items.map((p) => p.id), v == 'hideAll');
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'select', child: Text('Select all shown')),
                    PopupMenuItem(value: 'showAll', child: Text('Put every photo on the wall')),
                    PopupMenuItem(value: 'hideAll', child: Text('Take every photo off the wall')),
                  ],
                ),
              ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'all', label: Text('All')),
                ButtonSegment(value: 'on', label: Text('On the wall')),
                ButtonSegment(value: 'off', label: Text('Hidden')),
              ],
              selected: {_filter},
              onSelectionChanged: (s) => setState(() => _filter = s.first),
            ),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 12),
            child: Text(
                'Tap a photo to take it off or put it back on the wall. Hold to select several, then hide, '
                'show, or delete for good. Senders are never told.',
                style: TextStyle(color: Colors.white54)),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: shown.isEmpty
                ? Center(
                    child: Text(
                      _lib.items.isEmpty
                          ? 'No photos yet. Send some to ${widget.botName.isEmpty ? 'the bot' : '@${widget.botName}'} on Telegram.'
                          : 'Nothing in this filter.',
                      style: const TextStyle(color: Colors.white54),
                    ),
                  )
                : GridView.builder(
                    padding: const EdgeInsets.all(8),
                    gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 180,
                      mainAxisSpacing: 6,
                      crossAxisSpacing: 6,
                    ),
                    itemCount: shown.length,
                    itemBuilder: (_, i) => _tile(shown[i]),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _tile(PhotoItem p) {
    final selected = _selected.contains(p.id);
    return GestureDetector(
      onTap: () => _selecting ? _toggleSelect(p.id) : _setHidden([p.id], !p.hidden),
      onLongPress: () => _toggleSelect(p.id),
      child: Stack(
        fit: StackFit.expand,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Image(
              image: ResizeImage(FileImage(_lib.fileFor(p)), width: 300),
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const ColoredBox(
                color: Colors.black26,
                child: Icon(Icons.broken_image_outlined),
              ),
            ),
          ),
          if (p.hidden)
            DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0xAA000000),
                borderRadius: BorderRadius.circular(6),
              ),
              child: const Center(child: Icon(Icons.visibility_off, color: Colors.white70)),
            ),
          if (selected)
            DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(color: Theme.of(context).colorScheme.primary, width: 4),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Align(
                alignment: Alignment.topRight,
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(Icons.check_circle, color: Theme.of(context).colorScheme.primary),
                ),
              ),
            ),
          Positioned(
            left: 6,
            bottom: 4,
            right: 6,
            child: Text(
              p.fromName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11,
                color: Colors.white,
                shadows: [Shadow(blurRadius: 4, color: Colors.black)],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
