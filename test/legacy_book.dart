import 'package:bookkeeping/books.dart';
import 'package:sqflite/sqflite.dart';

// 旧版「总资产」使用主库。
Future<void> seedLegacyBook(Database db) async {
  await BookShelf(db).init();
  await db.insert('local_books', {'id': 0, 'name': '总资产'});
}
