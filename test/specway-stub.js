// Stands in for the specway CLI, so the tests need no key and no network.
// STUB_EXIT is the exit code; STUB_LOG, when set, collects the arguments.
const fs = require("fs");
const args = process.argv.slice(2);
if (process.env.STUB_LOG) fs.appendFileSync(process.env.STUB_LOG, args.join(" ") + "\n");
const code = Number(process.env.STUB_EXIT || 0);
const md = args.indexOf("--markdown");
if (md !== -1) fs.writeFileSync(args[md + 1], "<!-- specway-check -->\nstub\n");
const failed = code !== 0 && code !== 2;
console.log(JSON.stringify(
  failed ? { error: "stub error" }
  : args[0] === "check" ? { added: ["a"], changed: ["b", "c"], removed: [], breaking: ["b"] }
  : { added: 3, changed: 2, removed: 1, breaking: 0, guides: { added: ["intro"], updated: [], removed: [] } }
));
process.exit(code);
