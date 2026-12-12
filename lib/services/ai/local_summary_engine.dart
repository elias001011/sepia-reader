/// On-device summary generation, split by platform like the neural
/// speech engine: the implementation rests on `dart:io` and the
/// llama.cpp runtime, neither of which exists in the web build.
library;

export 'local_summary_types.dart';
export 'local_summary_engine_stub.dart'
    if (dart.library.io) 'local_summary_engine_io.dart';
