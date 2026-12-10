/**
 * Weather without a web search: Open-Meteo (free, no key, no account). Only the place name leaves the Mac.
 * One geocode + one forecast request, about a quarter second in all, against ~5 s for a search.
 */
export type Forecast = {
  place: string; unit: "F" | "C"; now: number; feels: number; code: number; wind: number; windUnit: string; isDay: boolean;
  days: Array<{ date: string; code: number; high: number; low: number; rain: number | null }>;
};

/** WMO weather codes → words and an SF Symbol. */
export function describe(code: number, isDay = true): { words: string; symbol: string } {
  if (code === 0) return { words: "Clear", symbol: isDay ? "sun.max.fill" : "moon.stars.fill" };
  if (code <= 2) return { words: code === 1 ? "Mostly clear" : "Partly cloudy", symbol: isDay ? "cloud.sun.fill" : "cloud.moon.fill" };
  if (code === 3) return { words: "Cloudy", symbol: "cloud.fill" };
  if (code === 45 || code === 48) return { words: "Fog", symbol: "cloud.fog.fill" };
  if (code >= 51 && code <= 57) return { words: "Drizzle", symbol: "cloud.drizzle.fill" };
  if (code >= 61 && code <= 67) return { words: code >= 65 ? "Heavy rain" : "Rain", symbol: code >= 65 ? "cloud.heavyrain.fill" : "cloud.rain.fill" };
  if ((code >= 71 && code <= 77) || code === 85 || code === 86) return { words: "Snow", symbol: "cloud.snow.fill" };
  if (code >= 80 && code <= 82) return { words: "Showers", symbol: "cloud.sun.rain.fill" };
  if (code >= 95) return { words: "Thunderstorms", symbol: "cloud.bolt.rain.fill" };
  return { words: "Mixed", symbol: "cloud.fill" };
}

const FAHRENHEIT = new Set(["US", "BS", "BZ", "KY", "PW", "LR"]);

/** Fahrenheit where people use it, going by the Mac's region. */
export function defaultUnit(locale = Intl.DateTimeFormat().resolvedOptions().locale): "F" | "C" {
  const region = /[-_]([A-Z]{2})\b/.exec(locale)?.[1] ?? "";
  return FAHRENHEIT.has(region) ? "F" : "C";
}

async function getJson(url: string): Promise<Record<string, unknown>> {
  const r = await fetch(url, { signal: AbortSignal.timeout(6000) });
  if (!r.ok) throw new Error(`weather service answered ${r.status}`);
  return (await r.json()) as Record<string, unknown>;
}

export async function forecast(place: string, unit: "F" | "C" = defaultUnit()): Promise<Forecast> {
  const geo = await getJson(`https://geocoding-api.open-meteo.com/v1/search?count=1&language=en&name=${encodeURIComponent(place.slice(0, 80))}`);
  const hit = (geo.results as Array<Record<string, unknown>> | undefined)?.[0];
  if (!hit) throw new Error(`couldn't find a place called "${place}"`);
  const q = new URLSearchParams({
    latitude: String(hit.latitude), longitude: String(hit.longitude), timezone: "auto", forecast_days: "5",
    current: "temperature_2m,apparent_temperature,weather_code,wind_speed_10m,is_day",
    daily: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max",
    temperature_unit: unit === "F" ? "fahrenheit" : "celsius", wind_speed_unit: unit === "F" ? "mph" : "kmh",
  });
  const w = await getJson(`https://api.open-meteo.com/v1/forecast?${q}`);
  return shape(w, [hit.name, hit.admin1 ?? hit.country].filter(Boolean).join(", "), unit);
}

export function shape(w: Record<string, unknown>, place: string, unit: "F" | "C"): Forecast {
  const c = (w.current ?? {}) as Record<string, number>;
  const d = (w.daily ?? {}) as Record<string, Array<number | string | null>>;
  const days = (d.time ?? []).map((date, i) => ({
    date: String(date), code: Number(d.weather_code?.[i] ?? 3), high: Math.round(Number(d.temperature_2m_max?.[i])), low: Math.round(Number(d.temperature_2m_min?.[i])),
    rain: d.precipitation_probability_max?.[i] == null ? null : Number(d.precipitation_probability_max[i]),
  }));
  return { place, unit, now: Math.round(c.temperature_2m), feels: Math.round(c.apparent_temperature), code: c.weather_code ?? 3, wind: Math.round(c.wind_speed_10m ?? 0),
    windUnit: unit === "F" ? "mph" : "km/h", isDay: c.is_day !== 0, days };
}

/** The forecast as a weather card for the notch. */
export function card(f: Forecast): Record<string, unknown> {
  const now = describe(f.code, f.isDay);
  const name = (date: string, i: number) => i === 0 ? "Today" : new Date(`${date}T12:00:00`).toLocaleDateString("en-US", { weekday: "long" });
  return {
    kind: "weather", title: f.place, subtitle: `${now.words} · feels ${f.feels}° · wind ${f.wind} ${f.windUnit}`, symbol: now.symbol, value: `${f.now}°`,
    items: f.days.map((d, i) => ({ title: name(d.date, i), detail: describe(d.code).words + (d.rain != null && d.rain >= 20 ? ` · ${d.rain}% rain` : ""), value: `${d.high}° / ${d.low}°`, symbol: describe(d.code).symbol })),
  };
}

export function summary(f: Forecast): string {
  const t = f.days[0];
  return `${f.place}: ${f.now}°${f.unit} now (feels ${f.feels}°), ${describe(f.code, f.isDay).words.toLowerCase()}, wind ${f.wind} ${f.windUnit}.` +
    (t ? ` Today ${t.high}°/${t.low}°${t.rain != null ? `, ${t.rain}% chance of rain` : ""}.` : "") +
    (f.days[1] ? ` Tomorrow ${describe(f.days[1].code).words.toLowerCase()}, ${f.days[1].high}°/${f.days[1].low}°.` : "") + " (Open-Meteo)";
}
