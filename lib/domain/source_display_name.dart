String sourceDisplayName(String sourceKey) => switch (sourceKey) {
  'eara' || 'jp-asmr' => 'Eara',
  'japanese-asmr' => 'Japanese ASMR',
  'asmr-one' => 'ASMR.ONE',
  'local' => '本地',
  _ => sourceKey,
};
