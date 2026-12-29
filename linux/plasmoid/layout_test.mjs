// The KDE widget lays out the app's reference cases exactly like the app.
// Run: node linux/plasmoid/layout_test.mjs
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

const here = new URL(".", import.meta.url);
const source = readFileSync(
  new URL("org.poulapp.poulplan.day/contents/code/layout.js", here), "utf8",
).replace(/^\.pragma library\s*$/m, "");
const cases = JSON.parse(
  readFileSync(new URL("../../test/fixtures/day_layout_cases.json", here), "utf8"),
);
let failures = 0;
for (const c of cases) {
  process.env.TZ = c.zone; // the widget reads times in the system zone
  const layoutDay = new Function(`${source}; return layoutDay;`)();
  const actual = layoutDay(c.events, c.day).map(
    ({ id, start, end, blockStart, blockEnd, column, columns }) =>
      ({ id, start, end, blockStart, blockEnd, column, columns }),
  );
  try {
    assert.deepEqual(actual, c.expected, c.name);
    console.log(`ok - ${c.name}`);
  } catch (e) {
    failures++;
    console.log(`not ok - ${c.name}\n${e.message}`);
  }
}
process.exit(failures ? 1 : 0);
