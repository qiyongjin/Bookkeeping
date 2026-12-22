const appName = '小戚记';
const backupExtension = '.qi';

String backupFileName(DateTime time) {
  final stamp = time.toIso8601String().substring(0, 19).replaceAll(':', '');
  return '$appName-全部账本-$stamp$backupExtension';
}
