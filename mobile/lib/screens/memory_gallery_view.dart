import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/memory_gallery_service.dart';

class MemoryGalleryView extends StatefulWidget {
  final MemoryGalleryService service;
  final Future<void> Function(String description)? onSpeakDescription;

  const MemoryGalleryView({
    super.key,
    required this.service,
    this.onSpeakDescription,
  });

  @override
  State<MemoryGalleryView> createState() => _MemoryGalleryViewState();
}

class _MemoryGalleryViewState extends State<MemoryGalleryView> {
  final TextEditingController _queryController = TextEditingController();
  final Map<String, Future<Uint8List>> _mediaRequests = {};
  final Map<String, Future<Uint8List>> _fullMediaRequests = {};
  List<MemoryGalleryItem> _items = const [];
  String _mode = 'recent';
  String? _error;
  bool _loading = true;
  bool _changing = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  Future<void> _load([String? query]) async {
    if (_changing) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await widget.service.load(
        query: query ?? _queryController.text,
      );
      if (!mounted) return;
      final availableIDs = page.items
          .where((item) => item.mediaAvailable)
          .map((item) => item.id)
          .toSet();
      _mediaRequests.removeWhere((id, _) => !availableIDs.contains(id));
      _fullMediaRequests.removeWhere((id, _) => !availableIDs.contains(id));
      setState(() {
        _items = page.items;
        _mode = page.mode;
        _error = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Your saved memories could not be loaded. Check the backend connection and try again.';
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<Uint8List> _mediaFor(String id) => _mediaRequests.putIfAbsent(
    id,
    () => widget.service.loadMedia(id, thumbnail: true),
  );

  Future<Uint8List> _fullMediaFor(String id) =>
      _fullMediaRequests.putIfAbsent(id, () => widget.service.loadMedia(id));

  void _replace(MemoryGalleryItem replacement) {
    setState(() {
      _items = [
        for (final item in _items)
          if (item.id == replacement.id) replacement else item,
      ];
    });
  }

  Future<bool> _confirm(String title, String explanation, String action) async {
    return await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(title),
            content: Text(explanation),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: Text(action),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _deleteMemory(MemoryGalleryItem item) async {
    final confirmed = await _confirm(
      'Delete this memory?',
      'This permanently deletes the observation, saved location, and protected image.',
      'Delete memory',
    );
    if (!confirmed || !mounted) return;
    await _change(() async {
      if (await widget.service.deleteMemory(item.id) && mounted) {
        _mediaRequests.remove(item.id);
        setState(
          () => _items = _items.where((entry) => entry.id != item.id).toList(),
        );
      }
    });
  }

  Future<void> _deleteMedia(MemoryGalleryItem item) async {
    final confirmed = await _confirm(
      'Delete protected image?',
      'This permanently deletes only the saved picture. The observation and its description remain.',
      'Delete image',
    );
    if (!confirmed || !mounted) return;
    await _change(() async {
      if (await widget.service.deleteMedia(item.id) && mounted) {
        _mediaRequests.remove(item.id);
        _fullMediaRequests.remove(item.id);
        _replace(item.withoutMedia());
      }
    });
  }

  Future<void> _deleteLocation(MemoryGalleryItem item) async {
    final confirmed = await _confirm(
      'Delete saved location?',
      'This removes only the coordinates. The observation and protected image remain.',
      'Delete location',
    );
    if (!confirmed || !mounted) return;
    await _change(() async {
      if (await widget.service.deleteLocation(item.id) && mounted) {
        _replace(item.withoutLocation());
      }
    });
  }

  Future<void> _change(Future<void> Function() action) async {
    if (_changing) return;
    setState(() {
      _changing = true;
      _error = null;
    });
    try {
      await action();
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'The selected memory could not be changed. Try again.';
        });
      }
    } finally {
      if (mounted) setState(() => _changing = false);
    }
  }

  String _description(MemoryGalleryItem item) {
    final parts = <String>[
      item.summary,
      'Captured ${MaterialLocalizations.of(context).formatFullDate(item.createdAt.toLocal())} at ${TimeOfDay.fromDateTime(item.createdAt.toLocal()).format(context)}.',
      if (item.objectLabels.isNotEmpty)
        'Objects: ${item.objectLabels.join(', ')}.',
      if (item.extractedText.isNotEmpty)
        'Recognized text: ${item.extractedText}.',
      if (item.location.isAvailable)
        'Saved location ${item.location.latitude!.toStringAsFixed(5)}, ${item.location.longitude!.toStringAsFixed(5)}.',
      if (item.mediaAvailable) 'A privacy-protected image is available.',
    ];
    return parts.join(' ');
  }

  Future<void> _openImage(MemoryGalleryItem item) async {
    late final Uint8List bytes;
    try {
      bytes = await _fullMediaFor(item.id);
    } catch (_) {
      _fullMediaRequests.remove(item.id);
      if (mounted) {
        setState(() {
          _error = 'The full protected image is unavailable. Try again.';
        });
      }
      return;
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog.fullscreen(
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Protected memory image'),
            actions: [
              if (widget.onSpeakDescription != null)
                IconButton(
                  tooltip: 'Speak description',
                  onPressed: () =>
                      unawaited(widget.onSpeakDescription!(_description(item))),
                  icon: const Icon(Icons.volume_up_outlined),
                ),
              IconButton(
                tooltip: 'Close image',
                onPressed: () => Navigator.pop(dialogContext),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          body: Column(
            children: [
              Expanded(
                child: Semantics(
                  image: true,
                  label: _description(item),
                  child: InteractiveViewer(
                    minScale: 0.8,
                    maxScale: 5,
                    child: Center(
                      child: Image.memory(
                        bytes,
                        fit: BoxFit.contain,
                        gaplessPlayback: true,
                        semanticLabel: _description(item),
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(item.summary),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _thumbnail(MemoryGalleryItem item) {
    if (!item.mediaAvailable) {
      return const SizedBox(
        width: 96,
        height: 76,
        child: Icon(Icons.image_not_supported_outlined, color: Colors.white54),
      );
    }
    return FutureBuilder<Uint8List>(
      future: _mediaFor(item.id),
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const SizedBox(
            width: 96,
            height: 76,
            child: Center(child: CircularProgressIndicator()),
          );
        }
        final bytes = snapshot.data;
        if (bytes == null) {
          return const SizedBox(
            width: 96,
            height: 76,
            child: Icon(Icons.broken_image_outlined, color: Colors.white54),
          );
        }
        return Semantics(
          button: true,
          label: 'Open protected image. ${item.summary}',
          child: InkWell(
            onTap: () => unawaited(_openImage(item)),
            borderRadius: BorderRadius.circular(12),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Image.memory(
                bytes,
                width: 96,
                height: 76,
                fit: BoxFit.cover,
                excludeFromSemantics: true,
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _card(MemoryGalleryItem item) {
    final location = item.location;
    final description = _description(item);
    return Semantics(
      container: true,
      label: description,
      child: Card(
        color: const Color(0xFF0F172A),
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _thumbnail(item),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.summary,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${item.createdAt.toLocal()} · expires ${item.expiresAt.toLocal()}',
                          style: const TextStyle(color: Colors.white60),
                        ),
                        if (item.objectLabels.isNotEmpty)
                          Text(
                            item.objectLabels.join(', '),
                            style: const TextStyle(color: Color(0xFFBFDBFE)),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              if (item.extractedText.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  'Recognized text: ${item.extractedText}',
                  style: const TextStyle(color: Colors.white70),
                ),
              ],
              if (item.mediaAvailable) ...[
                const SizedBox(height: 8),
                Text(
                  'Privacy processing: ${item.redactionVersion}',
                  style: const TextStyle(color: Colors.white60),
                ),
              ],
              if (location.isAvailable) ...[
                const SizedBox(height: 8),
                Text(
                  'Saved location: ${location.latitude!.toStringAsFixed(5)}, ${location.longitude!.toStringAsFixed(5)}'
                  '${location.accuracyMeters == null ? '' : ' · ±${location.accuracyMeters!.toStringAsFixed(0)} m'}\n'
                  'Acquired: ${location.acquiredAt!.toLocal()}',
                  style: const TextStyle(color: Color(0xFFB9D9CA)),
                ),
              ] else if (location.status == 'deleted') ...[
                const SizedBox(height: 8),
                const Text(
                  'Saved location deleted',
                  style: TextStyle(color: Colors.white60),
                ),
              ],
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (widget.onSpeakDescription != null)
                    OutlinedButton.icon(
                      onPressed: _changing
                          ? null
                          : () => unawaited(
                              widget.onSpeakDescription!(description),
                            ),
                      icon: const Icon(Icons.volume_up_outlined),
                      label: const Text('Describe'),
                    ),
                  if (item.mediaAvailable)
                    OutlinedButton.icon(
                      onPressed: _changing
                          ? null
                          : () => unawaited(_deleteMedia(item)),
                      icon: const Icon(Icons.hide_image_outlined),
                      label: const Text('Delete image'),
                    ),
                  if (location.canDelete)
                    OutlinedButton.icon(
                      onPressed: _changing
                          ? null
                          : () => unawaited(_deleteLocation(item)),
                      icon: const Icon(Icons.location_off_outlined),
                      label: const Text('Delete location'),
                    ),
                  FilledButton.tonalIcon(
                    onPressed: _changing
                        ? null
                        : () => unawaited(_deleteMemory(item)),
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Delete memory'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: const Text(
            'Persistent visual memory gallery',
            style: TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Authenticated $_mode results shared with the companion dashboard.',
          style: const TextStyle(color: Colors.white60),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('memory-gallery-search'),
          controller: _queryController,
          textInputAction: TextInputAction.search,
          onSubmitted: (query) => unawaited(_load(query)),
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            labelText: 'Search saved memories',
            hintText: 'Where did I see my laptop?',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: IconButton(
              tooltip: 'Clear search',
              onPressed: _loading
                  ? null
                  : () {
                      _queryController.clear();
                      unawaited(_load(''));
                    },
              icon: const Icon(Icons.clear),
            ),
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            FilledButton.icon(
              onPressed: _loading
                  ? null
                  : () => unawaited(_load(_queryController.text)),
              icon: const Icon(Icons.search),
              label: const Text('Search'),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: _loading ? null : () => unawaited(_load()),
              icon: const Icon(Icons.refresh),
              label: const Text('Refresh'),
            ),
          ],
        ),
        if (_loading) ...[
          const SizedBox(height: 16),
          const Center(child: CircularProgressIndicator()),
          Semantics(
            liveRegion: true,
            child: const Text(
              'Loading saved memories',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white70),
            ),
          ),
        ] else if (_error != null) ...[
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(
              _error!,
              key: const Key('memory-gallery-error'),
              style: const TextStyle(color: Color(0xFFFCA5A5)),
            ),
          ),
        ] else if (_items.isEmpty) ...[
          const SizedBox(height: 16),
          Semantics(
            liveRegion: true,
            child: const Text(
              'No saved memories match this search.',
              key: Key('memory-gallery-empty'),
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white70),
            ),
          ),
        ] else ...[
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(
              '${_items.length} saved ${_items.length == 1 ? 'memory' : 'memories'}',
              style: const TextStyle(color: Color(0xFFBFDBFE)),
            ),
          ),
          const SizedBox(height: 8),
          for (final item in _items) _card(item),
        ],
      ],
    );
  }
}
