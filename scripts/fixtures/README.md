# 人物志旧 schema 迁移夹具

`NovelReaderTests/Fixtures/CharacterHistoryLegacy.store` 是使用修复前的 SwiftData 模型实际生成的 SQLite 数据库，供 `BookCharacterHistoryDiskMigrationTests` 验证轻量迁移、早期信息保护和重开后的历史持久化。

- 原始模型版本：`f74efbf216f4fff7fd2548607dfd88246f7fa4d6`。
- 原始模型 SHA-256：`311708ca3682df9498d8d7f6baf7a1f30026336535ece9b30e2c644d096184f1`。
- 夹具 SHA-256：`1fd21529856363bc42a95bcdcf70f225a8f62f5788541f25d4dd89ea2277c804`；73,728 bytes。
- 生成时使用 macOS 原生 SwiftData、模块名 `NovelReader`，只注册 `BookCharacterEntry`；未注册其他业务模型。
- 旧表中没有 `ZHISTORYJSON` 列，只有一个固定 UUID 的虚构人物，首次章节 1、最近章节 39、姓名“后期真名”、摘要“后期身份”、别名“早期化名”。不含用户数据。

在仓库根目录重新生成（需要支持 SwiftData 的 macOS/Xcode）：

~~~sh
fixture_dir="$(mktemp -d /tmp/nr-character-legacy.XXXXXX)"
git show f74efbf216f4fff7fd2548607dfd88246f7fa4d6:NovelReader/Models/BookCharacterEntry.swift > "$fixture_dir/BookCharacterEntry.swift"
xcrun swiftc -module-name NovelReader "$fixture_dir/BookCharacterEntry.swift" scripts/fixtures/GenerateCharacterHistoryLegacy.swift -o "$fixture_dir/generate"
"$fixture_dir/generate" "$fixture_dir/CharacterHistoryLegacy.store"
python3 - "$fixture_dir/CharacterHistoryLegacy.store" <<'PY'
import sqlite3, sys
with sqlite3.connect(sys.argv[1]) as db:
    db.execute('PRAGMA wal_checkpoint(TRUNCATE)')
    db.execute('PRAGMA journal_mode=DELETE')
    assert db.execute('PRAGMA integrity_check').fetchone()[0] == 'ok'
    assert 'ZHISTORYJSON' not in {row[1] for row in db.execute('PRAGMA table_info(ZBOOKCHARACTERENTRY)')}
PY
cp "$fixture_dir/CharacterHistoryLegacy.store" NovelReaderTests/Fixtures/CharacterHistoryLegacy.store
~~~

SwiftData 会写入内部 store 标识，重建数据库的二进制哈希可以不同；schema、固定行内容及迁移测试才是验收依据。
