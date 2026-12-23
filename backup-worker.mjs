// Makes the day's copy of the database in a thread of its own (see startBackups in db.mjs), over a connection of its
// own that only reads: the server keeps answering meanwhile. db.mjs gives the copy its name once this ends well.
import { workerData } from 'node:worker_threads';
import { DatabaseSync } from 'node:sqlite';

const db = new DatabaseSync(workerData.file, { readOnly: true });
db.exec(`VACUUM INTO '${workerData.copy.replaceAll("'", "''")}'`);
db.close();
