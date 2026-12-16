/// One live-compile diagnostic, parsed from the node's compile
/// error text. [file]/[line]/[column] are null when the node did
/// not locate the problem — the message still shows in Problems,
/// it just has no gutter marker or click target.
class AmlDiagnostic {
  const AmlDiagnostic({
    required this.message,
    this.file,
    this.line,
    this.column,
  });

  final String message;
  final String? file;
  final int? line;
  final int? column;

  String get location {
    if (line == null) return file ?? '';
    final base = file == null ? '' : '$file:';
    return column == null ? '$base$line' : '$base$line:$column';
  }

  @override
  String toString() => location.isEmpty ? message : '$location: $message';
}

/// True when a compile failure looks like transport/node
/// unreachability rather than a source problem. Live diagnostics
/// degrade to an offline/stale state for these instead of
/// painting the editor with a fake problem.
bool isNodeUnreachableError(String error) {
  final e = error.toLowerCase();
  return e.contains('socket') ||
      e.contains('timed out') ||
      e.contains('timeout') ||
      e.contains('connection refused') ||
      e.contains('connection reset') ||
      e.contains('failed host lookup') ||
      e.contains('network is unreachable') ||
      e.contains('502') ||
      e.contains('503') ||
      e.contains('504') ||
      e.contains('no attempt made');
}

/// Parse node compile error text into diagnostics. Recognises, in
/// order: `path.aml:line:col: msg`, `path.aml:line: msg`,
/// `line N, column M: msg`, `line N: msg`, `(line N)`. Multi-line
/// errors yield one diagnostic per non-empty line so nothing the
/// node said is silently dropped. [knownFiles] disambiguates bare
/// filenames against project paths; [mainPath] is the default file
/// for located errors without one.
List<AmlDiagnostic> parseCompileDiagnostics(
  String error, {
  required String mainPath,
  Set<String> knownFiles = const {},
}) {
  final text = error.replaceFirst(RegExp(r'^Bad state:\s*'), '').trim();
  if (text.isEmpty) {
    return const [AmlDiagnostic(message: 'Compilation failed.')];
  }
  final fileLineCol =
      RegExp(r'^([\w./-]+\.aml):(\d+)(?::(\d+))?\s*[:\-]?\s*(.*)$');
  final lineCol = RegExp(
      r'^(?:error\s*[:\-]?\s*)?line\s+(\d+)(?:\s*,\s*column\s+(\d+))?\s*[:\-]?\s*(.*)$',
      caseSensitive: false);
  final parenLine = RegExp(r'\(line\s+(\d+)(?:\s*,\s*column\s+(\d+))?\)',
      caseSensitive: false);

  String resolveFile(String name) {
    if (knownFiles.contains(name)) return name;
    final byBase = knownFiles.where((f) => f == name || f.endsWith('/$name'));
    return byBase.isNotEmpty ? byBase.first : name;
  }

  final out = <AmlDiagnostic>[];
  for (final rawLine in text.split('\n')) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    final flc = fileLineCol.firstMatch(line);
    if (flc != null) {
      out.add(AmlDiagnostic(
        file: resolveFile(flc.group(1)!),
        line: int.parse(flc.group(2)!),
        column: flc.group(3) == null ? null : int.parse(flc.group(3)!),
        message:
            (flc.group(4) ?? '').trim().isEmpty ? line : flc.group(4)!.trim(),
      ));
      continue;
    }
    final lc = lineCol.firstMatch(line);
    if (lc != null) {
      out.add(AmlDiagnostic(
        file: mainPath,
        line: int.parse(lc.group(1)!),
        column: lc.group(2) == null ? null : int.parse(lc.group(2)!),
        message:
            (lc.group(3) ?? '').trim().isEmpty ? line : lc.group(3)!.trim(),
      ));
      continue;
    }
    final pl = parenLine.firstMatch(line);
    if (pl != null) {
      out.add(AmlDiagnostic(
        file: mainPath,
        line: int.parse(pl.group(1)!),
        column: pl.group(2) == null ? null : int.parse(pl.group(2)!),
        message: line,
      ));
      continue;
    }
    out.add(AmlDiagnostic(message: line));
  }
  return out.isEmpty ? [AmlDiagnostic(message: text)] : out;
}
