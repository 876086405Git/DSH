import { DatabaseSync } from 'node:sqlite';

/** Real in-memory SQLite adapter matching Cloudflare DurableObjectStorage.sql
 *  and transactionSync semantics so DDL, AUTOINCREMENT, UNIQUE constraints,
 *  and rollbacks are exercised against SQLite itself. */
export class SqliteDoStorage {
  readonly db = new DatabaseSync(':memory:');
  private txDepth = 0;

  readonly sql = {
    exec: <T extends Record<string, SqlStorageValue>>(query: string, ...bindings: SqlStorageValue[]) => {
      const stmt = this.db.prepare(query);
      const trimmed = query.trimStart().toUpperCase();
      const rows = trimmed.startsWith('SELECT') || trimmed.includes(' RETURNING ')
        ? (stmt.all(...bindings) as T[])
        : (stmt.run(...bindings), [] as T[]);
      let index = 0;
      return {
        toArray: () => rows.slice(),
        one: () => {
          if (rows.length !== 1) throw new Error(`Expected 1 row, got ${rows.length}`);
          return rows[0]!;
        },
        next: () =>
          index < rows.length ? { done: false as const, value: rows[index++]! } : { done: true as const, value: undefined },
        [Symbol.iterator]: function* () {
          yield* rows;
        },
      };
    },
  };

  transactionSync<T>(closure: () => T): T {
    const outer = this.txDepth === 0;
    const savepoint = `sp_${this.txDepth}`;
    this.txDepth++;
    this.db.exec(outer ? 'BEGIN IMMEDIATE' : `SAVEPOINT ${savepoint}`);
    try {
      const result = closure();
      this.db.exec(outer ? 'COMMIT' : `RELEASE SAVEPOINT ${savepoint}`);
      return result;
    } catch (err) {
      this.db.exec(outer ? 'ROLLBACK' : `ROLLBACK TO SAVEPOINT ${savepoint}`);
      if (!outer) this.db.exec(`RELEASE SAVEPOINT ${savepoint}`);
      throw err;
    } finally {
      this.txDepth--;
    }
  }
}
