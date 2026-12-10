import { test } from "node:test";
import assert from "node:assert/strict";
import { card, defaultUnit, describe, shape, summary } from "./weather.ts";

const raw = {
  current: { temperature_2m: 41.4, apparent_temperature: 35.2, weather_code: 61, wind_speed_10m: 9.6, is_day: 1 },
  daily: { time: ["2026-12-10", "2026-12-11"], weather_code: [61, 0], temperature_2m_max: [44.1, 39.6], temperature_2m_min: [36.2, 30.1], precipitation_probability_max: [80, null] },
};

test("shapes a forecast into rounded numbers", () => {
  const f = shape(raw, "New York, New York", "F");
  assert.equal(f.now, 41); assert.equal(f.feels, 35); assert.equal(f.days.length, 2);
  assert.deepEqual(f.days[0], { date: "2026-12-10", code: 61, high: 44, low: 36, rain: 80 });
  assert.equal(f.days[1].rain, null);
});

test("the card and the sentence come from the same numbers", () => {
  const f = shape(raw, "New York, New York", "F");
  const c = card(f) as { kind: string; value: string; items: Array<{ title: string; value: string; detail: string }> };
  assert.equal(c.kind, "weather"); assert.equal(c.value, "41°");
  assert.equal(c.items[0].title, "Today"); assert.equal(c.items[0].value, "44° / 36°"); assert.match(c.items[0].detail, /80% rain/);
  assert.equal(c.items[1].title, "Friday");
  assert.match(summary(f), /41°F now \(feels 35°\), rain/);
});

test("weather codes and units", () => {
  assert.equal(describe(0, false).symbol, "moon.stars.fill");
  assert.equal(describe(95).words, "Thunderstorms");
  assert.equal(defaultUnit("en-US"), "F"); assert.equal(defaultUnit("en-GB"), "C"); assert.equal(defaultUnit("fr"), "C");
});
