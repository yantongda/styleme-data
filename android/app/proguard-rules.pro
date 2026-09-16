# SQLCipher：保留原生类，避免 release 构建被混淆/裁剪导致运行时崩溃
-keep class net.sqlcipher.** { *; }
-keep class net.sqlcipher.database.** { *; }
-dontwarn net.sqlcipher.**
