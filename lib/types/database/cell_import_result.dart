class CellImportResult {
  final int convertedCells;
  final Set<String> importedPlmns;

  const CellImportResult({
    required this.convertedCells,
    required this.importedPlmns,
  });
}
