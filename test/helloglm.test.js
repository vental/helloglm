const test = require('node:test');
const assert = require('node:assert');
const { execFile } = require('node:child_process');
const path = require('node:path');

const BIN = path.join(__dirname, '..', 'bin', 'helloglm.js');

test('node bin/helloglm.js prints "Hello World\\n" to stdout and exits 0', (t, done) => {
  execFile(process.execPath, [BIN], (err, stdout, stderr) => {
    assert.strictEqual(stdout, 'Hello World\n');
    if (err) {
      assert.strictEqual(err.code, 0);
    }
    done();
  });
});
