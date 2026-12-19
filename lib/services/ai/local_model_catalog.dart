/// A downloadable on-device summary model.
///
/// Weights are never bundled with the app: the user downloads the chosen
/// model on demand, sees its size first, and can delete it. The catalog
/// itself is plain data and is imported by the Lite build too (the
/// settings sheet lists the models there); what Lite leaves out is the
/// on-device runtime, via the stub engine.
class LocalSummaryModel {
  const LocalSummaryModel({
    required this.id,
    required this.label,
    required this.repo,
    required this.file,
    required this.approxBytes,
    required this.license,
    required this.chunkChars,
  });

  final String id;
  final String label;

  /// Hugging Face repository and file inside it.
  final String repo;
  final String file;
  final int approxBytes;
  final String license;

  /// Document characters per generation pass. Sized for an 8K-token
  /// context with room for the prompt and the summary itself; longer
  /// documents are summarized in parts and combined.
  final int chunkChars;

  Uri get downloadUri =>
      Uri.https('huggingface.co', '/$repo/resolve/main/$file');

  String get sizeLabel {
    final mb = approxBytes / (1024 * 1024);
    return mb >= 1024
        ? '${(mb / 1024).toStringAsFixed(2)} GB'
        : '${mb.round()} MB';
  }
}

const localSummaryModels = <LocalSummaryModel>[
  LocalSummaryModel(
    id: 'lfm3-1.7b-q4km',
    label: 'Liquid LFM3-1.7B Q4_K_M',
    repo: 'LiquidAI/LFM3-1.7B-GGUF',
    file: 'LFM3-1.7B-Q4_K_M.gguf',
    approxBytes: 1100000000,
    license: 'LFM Open License v1.0',
    chunkChars: 14000,
  ),
  LocalSummaryModel(
    id: 'qwen3.5-0.8b-q4km',
    label: 'Qwen3.5-0.8B Q4_K_M',
    repo: 'axteam/Qwen3.5-0.8B-GGUF',
    file: 'Qwen3.5-0.8B-Q4_K_M.gguf',
    approxBytes: 540000000,
    license: 'Apache-2.0',
    chunkChars: 14000,
  ),
  LocalSummaryModel(
    id: 'lfm2.5-350m-qad-q4',
    label: 'Liquid LFM2.5-350M QAD Q4_0',
    repo: 'LiquidAI/LFM2.5-350M-GGUF',
    file: 'LFM2.5-350M-QAD-Q4_0.gguf',
    approxBytes: 219000000,
    license: 'LFM Open License v1.0',
    chunkChars: 10000,
  ),
];

LocalSummaryModel localSummaryModelById(String id) =>
    localSummaryModels.firstWhere(
      (model) => model.id == id,
      orElse: () => localSummaryModels.first,
    );
