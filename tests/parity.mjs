import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import { mkdirSync, mkdtempSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { createRequire } from "node:module";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";

const exe = resolve(process.argv[2]);
const root = mkdtempSync(join(tmpdir(), "glob-zig-"));
const compare = (a, b) => Buffer.compare(Buffer.from(a), Buffer.from(b));
const patterns = [
  ["src/A.sol/**"], ["src/A.sol/**/**"], ["{src/A.sol,src/sub}/**"],
  ["src/*.sol/**"], ["src/*/**"], ["src/**/A.sol/**"], ["src/./*.sol"],
  ["src/{.,sub}/*.sol"], ["src/**/./*.sol"], ["./src//*.sol"], ["src/A.sol/."],
  ["src/{A.sol,sub/}"], ["src/{a\\,b,c}.sol"], ["src/a\\,b.sol/**"],
  ["src/\\{a,b\\}.sol"], ["src/f{01..03}"], ["src/{1,2}/**"],
  ["src/**/*.sol"], ["./src/**/*.sol", "src/C.sol"], ["src/{C,Z}.sol"],
  ["src/{A,{B,C}}.sol", "test/*.sol"], ["src/?.sol"], ["src/[AC].sol"],
  ["src/dir.sol/"], ["src/**/"], ["**/*.SOL"], ["src/*,*.sol"],
  ["src/a\\,b.sol"], ["src/@(A|C).sol"], ["src/+(A|B).sol"], ["src/*[ab].sol"],
  ["src/.hidden/*.sol"], ["src/**/*.sol", "!src/C.sol"], ["!x"], ["#x"],
  ["**/*"], ["**"], [".*"], ["**/.empty"], ["docs/read me.md"],
  ["src/missing", "src/missing"], ["src/*", "src/**/*", "src/*"],
  ["**/🍀.sol"], ["src/.dot.sol"], ["src/{1..4}.sol"], ["src/A.sol", "src/A.sol"],
];
for (const folder of ["src", "test", "src/sub", "lib", "lib/sub", ".config"]) {
  for (const leaf of ["*", "A.sol", "[AB].sol", "?.sol", "{A,B}.*", "*.sol", "*.ts", "🍀.*", "C*"]) {
    patterns.push([folder + "/" + leaf], [folder + "/**/" + leaf]);
  }
}

try {
  const files = ["!x", "#x", "src/dir.sol/Q.sol", "src/{a,b}.sol", "src/f01", "src/f02", "src/f03", "src/.hidden/X.sol", "src/line\nbreak.sol", "docs/read me.md"];
  for (const dir of ["src", "test", "src/sub", "lib", "lib/sub", ".config"]) {
    for (const leaf of ["A.sol", "B.ts", "C.sol", "🍀.sol", "a,b.sol", "Z.SOL", ".empty", ".dot.sol", "2.sol"]) {
      files.push(dir + "/" + leaf);
    }
  }
  for (const file of files) {
    mkdirSync(dirname(join(root, file)), { recursive: true });
    writeFileSync(join(root, file), "");
  }
  const snapshots = patterns.map((args) => JSON.parse(execFileSync(exe, [root, ...args], { encoding: "utf8" })));
  for (const [suite, version] of [["cli", "11.0.16"], ["bundler", "11.0.18"]]) {
    const load = createRequire(new URL("./" + suite + "/package.json", import.meta.url));
    const { globSync } = load("glob");
    assert.equal(load("./node_modules/glob/package.json").version, "15.0.8");
    assert.equal(load("./node_modules/minimatch/package.json").version, version);
    for (const [i, args] of patterns.entries()) {
      const expected = globSync(args, { cwd: root, nodir: true }).sort(compare);
      assert.deepEqual(snapshots[i], expected, suite + " " + JSON.stringify(args));
    }
    console.log("Matched", patterns.length, "selections on", files.length, "files with minimatch", version);
  }
  const rejected = (argv, code, message) => {
    const result = spawnSync(exe, argv, { encoding: "utf8" });
    assert.equal(result.status, code, result.stderr);
    assert.equal(result.stdout, "");
    assert.ok(result.stderr.includes(message), result.stderr);
  };
  rejected([root], 2, "usage");
  rejected([join(root, "missing"), "*"], 1, "cannot open root");
  rejected([root, "*", "../other"], 1, "InvalidPattern");
  rejected([root, "{1..4097}"], 1, "ExpansionLimit");
  rejected([root, "src/A.sol", "{ok,..}/"], 1, "InvalidPattern");
  rejected([root, "src/A.sol", "{1..4096}/"], 1, "ExpansionLimit");
  symlinkSync("src/A.sol", join(root, "alias.sol"));
  rejected([root, "**/*.sol"], 1, "SymlinkEncountered");
  console.log("All seven CLI error checks passed");
} finally {
  rmSync(root, { recursive: true, force: true });
}
