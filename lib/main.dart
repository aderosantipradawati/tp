import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import 'filters/filter_engine.dart';
import 'filters/image_bridge.dart';

void main() {
  runApp(const ThermalCameraApp());
}

class ThermalCameraApp extends StatelessWidget {
  const ThermalCameraApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Thermal Filter Preview',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.black),
        useMaterial3: true,
      ),
      home: const FilterPreviewScreen(),
    );
  }
}

class FilterPreviewScreen extends StatefulWidget {
  const FilterPreviewScreen({super.key});

  @override
  State<FilterPreviewScreen> createState() => _FilterPreviewScreenState();
}

class _FilterPreviewScreenState extends State<FilterPreviewScreen> {
  Uint8List? _originalBytes;
  LumaBuffer? _sourceLuma;
  Uint8List? _previewPngBytes;
  String _selectedFilterId = presetRecipes.keys.first;
  bool _isProcessing = false;

  final ImagePicker _picker = ImagePicker();

  Future<void> _pickImage() async {
    final XFile? picked = await _picker.pickImage(source: ImageSource.gallery);
    if (picked == null) return;

    final bytes = await picked.readAsBytes();
    setState(() {
      _originalBytes = bytes;
      _isProcessing = true;
    });

    // Decoding + resizing happens once per picked photo; re-running just the
    // recipe when the user switches filters is much cheaper than re-decoding.
    final luma = decodeToLuma(bytes);
    setState(() {
      _sourceLuma = luma;
    });
    _applyFilter();
  }

  void _applyFilter() {
    if (_sourceLuma == null) return;
    setState(() => _isProcessing = true);

    final recipe = presetRecipes[_selectedFilterId]!;
    final result = recipe.run(_sourceLuma!);
    final pngBytes = lumaToPngBytes(result);

    setState(() {
      _previewPngBytes = pngBytes;
      _isProcessing = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Thermal Filter Preview')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            children: [
              Expanded(
                child: Center(
                  child: _previewPngBytes != null
                      ? Image.memory(_previewPngBytes!, gaplessPlayback: true)
                      : _originalBytes != null
                          ? Image.memory(_originalBytes!)
                          : const Text(
                              'Pick a photo to preview thermal filters',
                              textAlign: TextAlign.center,
                            ),
                ),
              ),
              if (_isProcessing) const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: CircularProgressIndicator(),
              ),
              const SizedBox(height: 8),
              // Filter picker: one chip per preset recipe. Swapping filters
              // just re-runs the recipe against the already-decoded luma
              // buffer -- no re-decoding, so this stays snappy.
              SizedBox(
                height: 48,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: presetRecipes.entries.map((entry) {
                    final isSelected = entry.key == _selectedFilterId;
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: ChoiceChip(
                        label: Text(entry.value.name),
                        selected: isSelected,
                        onSelected: (_) {
                          setState(() => _selectedFilterId = entry.key);
                          _applyFilter();
                        },
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: _pickImage,
                icon: const Icon(Icons.photo_library),
                label: const Text('Pick a photo'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
