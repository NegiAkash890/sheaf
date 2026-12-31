import Foundation

enum Schema {
    static let migrations: [String] = [
        """
        CREATE TABLE roots(id INTEGER PRIMARY KEY, path TEXT UNIQUE NOT NULL, added_at REAL);
        CREATE TABLE files(
            id INTEGER PRIMARY KEY,
            root_id INTEGER NOT NULL REFERENCES roots(id) ON DELETE CASCADE,
            path TEXT UNIQUE NOT NULL, name TEXT NOT NULL, ext TEXT,
            size INTEGER, mtime REAL, ctime REAL, uti TEXT,
            status TEXT NOT NULL DEFAULT 'pending',
            summary TEXT, doc_type TEXT, topics TEXT, suggested_name TEXT,
            extract_method TEXT, error TEXT, analyzed_at REAL,
            missing INTEGER NOT NULL DEFAULT 0, vector BLOB);
        CREATE INDEX files_root ON files(root_id);
        CREATE TABLE chunks(id INTEGER PRIMARY KEY,
            file_id INTEGER NOT NULL REFERENCES files(id) ON DELETE CASCADE,
            idx INTEGER, text TEXT, vector BLOB);
        CREATE INDEX chunks_file ON chunks(file_id);
        CREATE TABLE entities(id INTEGER PRIMARY KEY, name TEXT NOT NULL, norm TEXT NOT NULL UNIQUE, type TEXT);
        CREATE TABLE file_entities(
            file_id INTEGER REFERENCES files(id) ON DELETE CASCADE,
            entity_id INTEGER REFERENCES entities(id) ON DELETE CASCADE,
            PRIMARY KEY(file_id, entity_id));
        CREATE INDEX fe_entity ON file_entities(entity_id);
        CREATE TABLE relationships(id INTEGER PRIMARY KEY,
            a INTEGER REFERENCES files(id) ON DELETE CASCADE,
            b INTEGER REFERENCES files(id) ON DELETE CASCADE,
            kind TEXT, weight REAL, explanation TEXT, UNIQUE(a, b, kind));
        CREATE INDEX rel_a ON relationships(a);
        CREATE INDEX rel_b ON relationships(b);
        CREATE TABLE clusters(id INTEGER PRIMARY KEY, label TEXT, description TEXT, rationale TEXT, created_at REAL);
        CREATE TABLE cluster_members(
            cluster_id INTEGER REFERENCES clusters(id) ON DELETE CASCADE,
            file_id INTEGER REFERENCES files(id) ON DELETE CASCADE,
            score REAL, PRIMARY KEY(cluster_id, file_id));
        CREATE TABLE plans(id INTEGER PRIMARY KEY, root_id INTEGER, created_at REAL, status TEXT);
        CREATE TABLE plan_ops(id INTEGER PRIMARY KEY,
            plan_id INTEGER REFERENCES plans(id) ON DELETE CASCADE,
            file_id INTEGER, src TEXT, dst TEXT, reason TEXT,
            approved INTEGER DEFAULT 1, status TEXT DEFAULT 'proposed', note TEXT);
        CREATE TABLE transactions(id INTEGER PRIMARY KEY, plan_id INTEGER, created_at REAL, state TEXT);
        CREATE TABLE journal(id INTEGER PRIMARY KEY,
            tx_id INTEGER REFERENCES transactions(id) ON DELETE CASCADE,
            seq INTEGER, op TEXT, file_id INTEGER, src TEXT, dst TEXT, state TEXT, ts REAL);
        CREATE TABLE settings(key TEXT PRIMARY KEY, value TEXT);
        """,
        """
        ALTER TABLE files ADD COLUMN content_hash TEXT;
        CREATE INDEX files_hash ON files(content_hash);
        """,
        """
        ALTER TABLE files ADD COLUMN deep INTEGER NOT NULL DEFAULT 0;
        UPDATE files SET deep=1 WHERE summary IS NOT NULL AND summary<>'';
        """,
        """
        CREATE TABLE pins(file_id INTEGER PRIMARY KEY REFERENCES files(id) ON DELETE CASCADE, label TEXT NOT NULL);
        UPDATE files SET status='pending' WHERE extract_method='metadata' AND uti='com.adobe.pdf';
        """,
        """
        CREATE TABLE plan_folders(plan_id INTEGER REFERENCES plans(id) ON DELETE CASCADE, folder TEXT NOT NULL,
            note TEXT, existing INTEGER NOT NULL DEFAULT 0, group_label TEXT, PRIMARY KEY(plan_id, folder));
        CREATE TABLE dismissed_suggestions(file_id INTEGER REFERENCES files(id) ON DELETE CASCADE, label TEXT NOT NULL,
            PRIMARY KEY(file_id, label));
        """,
        """
        CREATE VIRTUAL TABLE chunks_fts USING fts5(text, content='chunks', content_rowid='id',
            tokenize='porter unicode61 remove_diacritics 2');
        CREATE TRIGGER chunks_fts_ai AFTER INSERT ON chunks BEGIN
            INSERT INTO chunks_fts(rowid, text) VALUES (new.id, new.text); END;
        CREATE TRIGGER chunks_fts_ad AFTER DELETE ON chunks BEGIN
            INSERT INTO chunks_fts(chunks_fts, rowid, text) VALUES ('delete', old.id, old.text); END;
        CREATE TRIGGER chunks_fts_au AFTER UPDATE ON chunks BEGIN
            INSERT INTO chunks_fts(chunks_fts, rowid, text) VALUES ('delete', old.id, old.text);
            INSERT INTO chunks_fts(rowid, text) VALUES (new.id, new.text); END;
        INSERT INTO chunks_fts(chunks_fts) VALUES ('rebuild');
        """,
        """
        CREATE TABLE pages(id INTEGER PRIMARY KEY,
            file_id INTEGER NOT NULL REFERENCES files(id) ON DELETE CASCADE,
            page INTEGER NOT NULL, text TEXT NOT NULL);
        CREATE INDEX pages_file ON pages(file_id);
        CREATE VIRTUAL TABLE pages_fts USING fts5(text, content='pages', content_rowid='id',
            tokenize='porter unicode61 remove_diacritics 2');
        CREATE TRIGGER pages_fts_ai AFTER INSERT ON pages BEGIN
            INSERT INTO pages_fts(rowid, text) VALUES (new.id, new.text); END;
        CREATE TRIGGER pages_fts_ad AFTER DELETE ON pages BEGIN
            INSERT INTO pages_fts(pages_fts, rowid, text) VALUES ('delete', old.id, old.text); END;
        CREATE TRIGGER pages_fts_au AFTER UPDATE ON pages BEGIN
            INSERT INTO pages_fts(pages_fts, rowid, text) VALUES ('delete', old.id, old.text);
            INSERT INTO pages_fts(rowid, text) VALUES (new.id, new.text); END;
        ALTER TABLE files ADD COLUMN read_mtime REAL;
        ALTER TABLE files ADD COLUMN read_method TEXT;
        INSERT INTO pages(file_id, page, text)
            SELECT file_id, 0, group_concat(text, char(10)) FROM (SELECT file_id, text FROM chunks ORDER BY file_id, idx)
            GROUP BY file_id;
        """,
        // Names the reasoning model has checked; their kind is kept as it said.
        """
        ALTER TABLE entities ADD COLUMN verified INTEGER NOT NULL DEFAULT 0;
        """,
        // How well each file fits its collection: 0 strong, 1 weak, 2 very weak (kept, not shown).
        """
        ALTER TABLE cluster_members ADD COLUMN tier INTEGER NOT NULL DEFAULT 0;
        """,
        // One vector per file made for grouping (the embedding model's clustering task), kept apart from the
        // search vectors: what a file is about, not how well it answers a query.
        """
        CREATE TABLE cluster_vectors(file_id INTEGER PRIMARY KEY REFERENCES files(id) ON DELETE CASCADE,
            tag TEXT NOT NULL, vector BLOB NOT NULL);
        """,
        // Where a download came from ("Gmail", "Slack", a website), read from the file's own macOS stamp.
        """
        ALTER TABLE files ADD COLUMN source TEXT;
        """,
        // A few words on each planned move about what the file shares with its group ("Mentions Suresh Rao").
        """
        ALTER TABLE plan_ops ADD COLUMN brief TEXT NOT NULL DEFAULT '';
        """,
        // How a suggested name was made: "recipe" (built from values read off the page) or "model" (free-form).
        """
        ALTER TABLE files ADD COLUMN name_source TEXT;
        """,
        // What Sheaf learns about naming: the values a recipe name was built from (so it can be rebuilt in your
        // style), issuers seen per kind of paper, the pattern you showed it per kind, and your renames of other files.
        """
        ALTER TABLE files ADD COLUMN name_values TEXT;
        CREATE TABLE issuers(kind TEXT NOT NULL, name TEXT NOT NULL, source TEXT NOT NULL, seen INTEGER NOT NULL DEFAULT 1,
            PRIMARY KEY(kind, name, source));
        CREATE TABLE name_styles(kind TEXT PRIMARY KEY, pattern TEXT NOT NULL);
        CREATE TABLE name_examples(id INTEGER PRIMARY KEY, excerpt TEXT NOT NULL, name TEXT NOT NULL);
        """,
        // Which file was opened for which search, and how many files were moved by hand when (see Lessons).
        """
        CREATE TABLE search_picks(words TEXT NOT NULL, file_id INTEGER NOT NULL REFERENCES files(id) ON DELETE CASCADE,
            seen INTEGER NOT NULL DEFAULT 1, at REAL NOT NULL, PRIMARY KEY(words, file_id));
        CREATE TABLE corrections(at REAL NOT NULL, files INTEGER NOT NULL);
        """,
        // What a photo looks like, as one vector from the picture model. Kept apart from the text vectors, so
        // collections, related files and document search stay as they are. An empty vector: it could not be read.
        """
        CREATE TABLE picture_vectors(file_id INTEGER PRIMARY KEY REFERENCES files(id) ON DELETE CASCADE,
            tag TEXT NOT NULL, content_hash TEXT NOT NULL, vector BLOB NOT NULL, made_at REAL NOT NULL);
        CREATE INDEX picture_hash ON picture_vectors(content_hash);
        """,
        // When a file went missing, so the text of one that is gone for good can be forgotten; those missing already count
        // from now. And files put by hand into a collection that has no name yet, which cannot be pinned by name until it has.
        """
        ALTER TABLE files ADD COLUMN missing_at REAL;
        UPDATE files SET missing_at=strftime('%s','now') WHERE missing=1;
        CREATE TABLE pins_waiting(file_id INTEGER PRIMARY KEY REFERENCES files(id) ON DELETE CASCADE, cluster_id INTEGER NOT NULL);
        """,
        // Where a file was when it left, so one that comes back goes to its own collection and nothing else moves.
        """
        CREATE TABLE places_left(file_id INTEGER PRIMARY KEY REFERENCES files(id) ON DELETE CASCADE, label TEXT NOT NULL, companions TEXT NOT NULL);
        """,
        // The folders Sheaf made for chapters, and the folder of the collection each is in. A chapter can be renamed or taken away
        // later; its old folder must never be taken for the folder of the collection.
        """
        CREATE TABLE chapter_places(folder TEXT PRIMARY KEY, home TEXT NOT NULL, label TEXT NOT NULL, path TEXT NOT NULL);
        """,
        // What was done, by change, and what is planned, by plan and file. Without these every look at History read all of it.
        """
        CREATE INDEX IF NOT EXISTS journal_tx ON journal(tx_id);
        CREATE INDEX IF NOT EXISTS plan_ops_plan ON plan_ops(plan_id, file_id);
        """,
        // The word index is made again for a passage or a page only when its words change, not when its vector is saved in less room.
        """
        DROP TRIGGER chunks_fts_au;
        CREATE TRIGGER chunks_fts_au AFTER UPDATE OF text ON chunks BEGIN
            INSERT INTO chunks_fts(chunks_fts, rowid, text) VALUES ('delete', old.id, old.text);
            INSERT INTO chunks_fts(rowid, text) VALUES (new.id, new.text); END;
        DROP TRIGGER pages_fts_au;
        CREATE TRIGGER pages_fts_au AFTER UPDATE OF text ON pages BEGIN
            INSERT INTO pages_fts(pages_fts, rowid, text) VALUES ('delete', old.id, old.text);
            INSERT INTO pages_fts(rowid, text) VALUES (new.id, new.text); END;
        """,
        // 1 for a file that is in its collection because Sheaf organised it into that collection's folder (see KeptFolders).
        """
        ALTER TABLE pins ADD COLUMN folder INTEGER NOT NULL DEFAULT 0;
        """,
        // Which file was moved, not only where (see FileMark). Empty for what was done before 0.2.0.
        """
        ALTER TABLE journal ADD COLUMN mark TEXT;
        """,
    ]

    static func migrate(_ db: Database) throws {
        let current = Int(try db.query("PRAGMA user_version").first?["user_version"].int ?? 0)
        for (i, sql) in migrations.enumerated() where i >= current {
            try db.transaction {
                try db.exec(sql)
                try db.exec("PRAGMA user_version = \(i + 1)")
            }
        }
    }
}
