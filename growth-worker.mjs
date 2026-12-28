// The recorder writes on the main connection. This worker reads each chart
// from one SQLite snapshot, including the Rust sample summary.
import { parentPort, workerData } from 'node:worker_threads';
import { DatabaseSync } from 'node:sqlite';
import { createGrowth } from './growth.mjs';

const db = new DatabaseSync(workerData, { readOnly: true });
const growth = createGrowth({ db, tickMs: 0, readOnly: true });
parentPort.on('message', ({ id, range, at, revision }) => {
  try {
    db.exec('BEGIN');
    let result;
    try {
      result = growth.history(range, at, revision);
      db.exec('COMMIT');
    } catch (error) {
      db.exec('ROLLBACK');
      throw error;
    }
    parentPort.postMessage({ id, result });
  } catch (error) {
    parentPort.postMessage({ id, error: error.message });
  }
});
