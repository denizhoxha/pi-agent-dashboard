#!/usr/bin/env node
// App Store Connect API client for the PiGo Mobile release scripts. Zero dependencies.
//
//   node ios/ops/asc.mjs check
//   node ios/ops/asc.mjs wait-build  --version 1.0.1 --build 3 [--timeout 3600]
//   node ios/ops/asc.mjs testflight  --version 1.0.1 --build 3 --notes notes.txt
//   node ios/ops/asc.mjs production  --version 1.0.1 --build 3 [--whats-new notes.txt] [--exclude-eu] [--replace-in-review] [--submit]
//   node ios/ops/asc.mjs status          (builds, review states, groups, testers + their invite state)
//   node ios/ops/asc.mjs invite          (re-send TestFlight invites to the internal group)
//
// Credentials come from the environment (lib.sh loads ~/.appstoreconnect/pigo.env):
//   ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH, REVIEW_CONTACT_{FIRST,LAST,EMAIL,PHONE}
// Every command ends with a line "RESULT: <WORD>" and writes KEY=value lines
// (links, states) to $ASC_OUT when that variable is set.
import { createSign, createHash } from "node:crypto";
import { readFileSync, readdirSync, appendFileSync, statSync } from "node:fs";
import { join, dirname, resolve } from "node:path";
import { homedir } from "node:os";
import { fileURLToPath } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
// Load ~/.appstoreconnect/pigo.env when run directly (lib.sh already exports it).
try {
  const envFile = (process.env.PI_ASC_ENV || join(homedir(), ".appstoreconnect/pigo.env")).replace(/^~/, homedir());
  for (const line of readFileSync(envFile, "utf8").split("\n")) {
    const m = line.match(/^\s*([A-Z_]+)=(.*)$/);
    if (m && !process.env[m[1]]) process.env[m[1]] = m[2].replace(/\s+#.*$/, "").trim();
  }
} catch { /* no env file: token() reports what is missing */ }
const STORE = process.env.PI_STORE || resolve(HERE, "../AppStore");
const META = JSON.parse(readFileSync(join(STORE, "metadata.json"), "utf8"));
const BUNDLE_ID = process.env.PI_BUNDLE_ID || "com.gitrealm.pimobile";
const API = "https://api.appstoreconnect.apple.com";
const text = (v) => (Array.isArray(v) ? v.join("\n") : v);

const args = process.argv.slice(2);
const cmd = args[0];
const opt = (name, def) => {
  const i = args.indexOf(`--${name}`);
  if (i < 0) return def;
  const v = args[i + 1];
  return v === undefined || v.startsWith("--") ? true : v;
};

function log(msg) { console.log(`==> ${msg}`); }
function out(key, value) {
  console.log(`${key}=${value}`);
  if (process.env.ASC_OUT) appendFileSync(process.env.ASC_OUT, `${key}=${value}\n`);
}
function fail(msg) { console.error(`ERROR: ${msg}`); console.log("RESULT: ERROR"); process.exit(1); }
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// ---------- auth ----------
function token() {
  const kid = process.env.ASC_KEY_ID, iss = process.env.ASC_ISSUER_ID;
  const path = (process.env.ASC_KEY_PATH || join(homedir(), ".appstoreconnect/private_keys", `AuthKey_${kid}.p8`)).replace(/^~/, homedir());
  if (!kid || !iss) fail("ASC_KEY_ID / ASC_ISSUER_ID not set — fill ~/.appstoreconnect/pigo.env (see ios/ops/README.md)");
  let key;
  try { key = readFileSync(path, "utf8"); } catch { fail(`API key file not found: ${path}`); }
  const b64 = (o) => Buffer.from(JSON.stringify(o)).toString("base64url");
  const now = Math.floor(Date.now() / 1000);
  const body = `${b64({ alg: "ES256", kid, typ: "JWT" })}.${b64({ iss, iat: now, exp: now + 1100, aud: "appstoreconnect-v1" })}`;
  const sig = createSign("SHA256").update(body).sign({ key, dsaEncoding: "ieee-p1363" }).toString("base64url");
  return `${body}.${sig}`;
}
let jwt, jwtAt = 0;
async function api(method, path, body, { allow = [] } = {}) {
  if (!jwt || Date.now() - jwtAt > 15 * 60e3) { jwt = token(); jwtAt = Date.now(); }
  const res = await fetch(path.startsWith("http") ? path : API + path, {
    method,
    headers: { Authorization: `Bearer ${jwt}`, "Content-Type": "application/json" },
    body: body ? JSON.stringify(body) : undefined,
  });
  if (res.status === 204) return null;
  const json = await res.json().catch(() => ({}));
  if (!res.ok) {
    if (allow.includes(res.status)) return { _status: res.status, ...json };
    const detail = (json.errors || []).map((e) => `${e.title}: ${e.detail}${e.source?.pointer ? ` (${e.source.pointer})` : ""}`).join("; ");
    const err = new Error(`${method} ${path} → ${res.status} ${detail}`);
    err.status = res.status; err.errors = json.errors || [];
    throw err;
  }
  return json;
}
const get = (p, o) => api("GET", p, null, o);
const post = (p, b, o) => api("POST", p, b, o);
const patch = (p, b, o) => api("PATCH", p, b, o);
const del = (p, o) => api("DELETE", p, null, o);
const rel = (type, id) => ({ data: { type, id } });

// PATCH that drops attributes Apple does not know (schema drift) and retries.
async function patchAttrs(type, id, attributes) {
  let attrs = { ...attributes };
  for (let i = 0; i < 20; i++) {
    try { return await patch(`/v1/${type}/${id}`, { data: { type, id, attributes: attrs } }); }
    catch (e) {
      const bad = e.errors.filter((x) => !/missing a required attribute/i.test(x.detail || ""))
        .map((x) => x.source?.pointer?.split("/").pop()).filter((k) => k && k in attrs);
      if (e.status !== 409 && e.status !== 422 || !bad.length) throw e;
      for (const k of bad) { console.log(`    (skipping attribute Apple rejected: ${k})`); delete attrs[k]; }
    }
  }
}

// ---------- lookups ----------
async function app() {
  const r = await get(`/v1/apps?filter[bundleId]=${BUNDLE_ID}`);
  if (!r.data.length) fail(`no App Store Connect app with bundle id ${BUNDLE_ID}`);
  return r.data[0];
}
async function findBuild(appId, version, build) {
  const r = await get(`/v1/builds?filter[app]=${appId}&filter[version]=${build}&filter[preReleaseVersion.version]=${version}&limit=1`);
  return r.data[0];
}
async function waitBuild(appId, version, build, timeoutSec) {
  const end = Date.now() + timeoutSec * 1000;
  for (;;) {
    const b = await findBuild(appId, version, build);
    const st = b?.attributes.processingState || "NOT_YET_VISIBLE";
    if (st === "VALID") return b;
    if (st === "FAILED" || st === "INVALID") fail(`build ${version} (${build}) processing ${st} — check the email from App Store Connect`);
    if (Date.now() > end) fail(`build ${version} (${build}) still ${st} after ${timeoutSec}s`);
    log(`build ${version} (${build}): ${st} — waiting`);
    await sleep(30e3);
  }
}
function contact() {
  const c = {
    contactFirstName: process.env.REVIEW_CONTACT_FIRST, contactLastName: process.env.REVIEW_CONTACT_LAST,
    contactEmail: process.env.REVIEW_CONTACT_EMAIL, contactPhone: process.env.REVIEW_CONTACT_PHONE,
  };
  for (const [k, v] of Object.entries(c)) if (!v) fail(`${k} missing — set REVIEW_CONTACT_* in ~/.appstoreconnect/pigo.env`);
  return c;
}

// ---------- TestFlight ----------
async function ensureGroup(appId, name, attrs) {
  const groups = (await get(`/v1/apps/${appId}/betaGroups?limit=200`)).data;
  let g = groups.find((x) => x.attributes.name === name);
  if (!g) {
    log(`creating TestFlight group "${name}"`);
    g = (await post("/v1/betaGroups", { data: { type: "betaGroups", attributes: { name, ...attrs }, relationships: { app: rel("apps", appId) } } })).data;
  } else if (!attrs.isInternalGroup) {
    const want = { publicLinkEnabled: true, publicLinkLimitEnabled: true, publicLinkLimit: attrs.publicLinkLimit, feedbackEnabled: true };
    if (Object.entries(want).some(([k, v]) => g.attributes[k] !== v)) g = (await patchAttrs("betaGroups", g.id, want)).data;
  }
  return g;
}
async function testflight(appId, version, buildNo, notes) {
  const b = await waitBuild(appId, version, buildNo, Number(opt("timeout", 3600)));
  const m = META.beta;

  log("what-to-test notes");
  const locs = (await get(`/v1/builds/${b.id}/betaBuildLocalizations`)).data;
  const loc = locs.find((l) => l.attributes.locale === META.locale);
  if (loc) await patchAttrs("betaBuildLocalizations", loc.id, { whatsNew: notes });
  else await post("/v1/betaBuildLocalizations", { data: { type: "betaBuildLocalizations", attributes: { locale: META.locale, whatsNew: notes }, relationships: { build: rel("builds", b.id) } } });

  log("beta app information + review contact");
  const bal = (await get(`/v1/apps/${appId}/betaAppLocalizations`)).data.find((l) => l.attributes.locale === META.locale);
  const balAttrs = { description: m.description, feedbackEmail: process.env.REVIEW_CONTACT_EMAIL, privacyPolicyUrl: META.privacyPolicyUrl, marketingUrl: META.marketingUrl };
  if (bal) await patchAttrs("betaAppLocalizations", bal.id, balAttrs);
  else await post("/v1/betaAppLocalizations", { data: { type: "betaAppLocalizations", attributes: { locale: META.locale, ...balAttrs }, relationships: { app: rel("apps", appId) } } });
  const brd = (await get(`/v1/apps/${appId}/betaAppReviewDetail`)).data;
  await patchAttrs("betaAppReviewDetails", brd.id, { ...contact(), demoAccountRequired: false, notes: text(META.reviewNotes) });

  log(`internal group "${m.internalGroup}" (instant, no review)`);
  const internal = await ensureGroup(appId, m.internalGroup, { isInternalGroup: true, hasAccessToAllBuilds: true });
  if (!internal.attributes.hasAccessToAllBuilds)
    await post(`/v1/betaGroups/${internal.id}/relationships/builds`, { data: [{ type: "builds", id: b.id }] }, { allow: [409, 422] });

  log(`external group "${m.externalGroup}" with public link`);
  const external = await ensureGroup(appId, m.externalGroup, { publicLinkEnabled: true, publicLinkLimitEnabled: true, publicLinkLimit: m.publicLinkLimit, feedbackEnabled: true });
  await post(`/v1/betaGroups/${external.id}/relationships/builds`, { data: [{ type: "builds", id: b.id }] }, { allow: [409, 422] });

  const sub = await get(`/v1/builds/${b.id}/betaAppReviewSubmission`, { allow: [404] });
  let review = sub?.data?.attributes?.betaReviewState;
  if (!review) {
    log("submitting build for beta app review (needed for external testers)");
    const r = await post("/v1/betaAppReviewSubmissions", { data: { type: "betaAppReviewSubmissions", relationships: { build: rel("builds", b.id) } } }, { allow: [409, 422] });
    review = r?.data?.attributes?.betaReviewState || (r?._status ? `not submitted (${(r.errors || [])[0]?.detail || r._status})` : "WAITING_FOR_REVIEW");
  }
  const g = (await get(`/v1/betaGroups/${external.id}`)).data;
  out("APP_ID", appId);
  out("BUILD", `${version} (${buildNo})`);
  out("INTERNAL_GROUP", `${m.internalGroup} — installs now via the TestFlight app`);
  out("BETA_REVIEW", review);
  out("TESTFLIGHT_PUBLIC_LINK", g.attributes.publicLink || "(appears after the first beta review is approved)");
  out("TESTFLIGHT_CONSOLE", `https://appstoreconnect.apple.com/apps/${appId}/testflight/ios`);
  console.log("RESULT: TESTFLIGHT_READY");
}

// ---------- App Store ----------
const EDITABLE = new Set(["PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED", "INVALID_BINARY"]);
const vstate = (v) => v.attributes.appVersionState || v.attributes.appStoreState;
const md5 = (buf) => createHash("md5").update(buf).digest("hex");

async function ensurePricingAndAvailability(appId) {
  const ps = await get(`/v1/apps/${appId}/appPriceSchedule`, { allow: [404] });
  // An app always has a schedule object; it is "unset" until it holds a manual price.
  const prices = ps?.data ? (await get(`/v1/appPriceSchedules/${ps.data.id}/manualPrices?limit=1`, { allow: [404] }))?.data : null;
  if (!prices?.length) {
    log("setting price: Free");
    const pts = (await get(`/v1/apps/${appId}/appPricePoints?filter[territory]=USA&limit=200`)).data;
    const free = pts.find((p) => Number(p.attributes.customerPrice) === 0);
    if (!free) fail("no free price point found");
    await post("/v1/appPriceSchedules", {
      data: { type: "appPriceSchedules", relationships: { app: rel("apps", appId), baseTerritory: rel("territories", "USA"), manualPrices: { data: [{ type: "appPrices", id: "${p0}" }] } } },
      included: [{ type: "appPrices", id: "${p0}", attributes: { startDate: null }, relationships: { appPricePoint: rel("appPricePoints", free.id) } }],
    });
  }
  const av = await get(`/v1/apps/${appId}/appAvailabilityV2`, { allow: [404] });
  if (!av?.data) {
    log("setting availability: all territories");
    const terr = [];
    for (let next = "/v1/territories?limit=200"; next; ) { const r = await get(next); terr.push(...r.data); next = r.links?.next; }
    await post("/v2/appAvailabilities", {
      data: { type: "appAvailabilities", attributes: { availableInNewTerritories: true }, relationships: { app: rel("apps", appId), territoryAvailabilities: { data: terr.map((t) => ({ type: "territoryAvailabilities", id: `\${${t.id}}` })) } } },
      included: terr.map((t) => ({ type: "territoryAvailabilities", id: `\${${t.id}}`, attributes: { available: true }, relationships: { territory: rel("territories", t.id) } })),
    });
  }
}

const EU = ["AUT", "BEL", "BGR", "HRV", "CYP", "CZE", "DNK", "EST", "FIN", "FRA", "DEU", "GRC", "HUN", "IRL", "ITA",
  "LVA", "LTU", "LUX", "MLT", "NLD", "POL", "PRT", "ROU", "SVK", "SVN", "ESP", "SWE"];

/** Every territory available except metadata.excludeTerritories (and the EU with --exclude-eu). */
async function ensureTerritories(appId) {
  const exclude = new Set([...(META.excludeTerritories || []), ...(opt("exclude-eu") === true ? EU : [])]);
  const av = (await get(`/v1/apps/${appId}/appAvailabilityV2`)).data;
  const rows = [];
  for (let next = `/v2/appAvailabilities/${av.id}/territoryAvailabilities?limit=200&include=territory`; next; ) {
    const r = await get(next); rows.push(...r.data); next = r.links?.next;
  }
  let changed = 0;
  for (const ta of rows) {
    const terr = ta.relationships?.territory?.data?.id;
    const want = !exclude.has(terr);
    if (ta.attributes.available !== want) {
      await patchAttrs("territoryAvailabilities", ta.id, { available: want });
      changed++;
    }
  }
  const live = rows.length - [...exclude].filter((t) => rows.some((r) => r.relationships?.territory?.data?.id === t)).length;
  log(`availability: ${live} countries/regions${exclude.size ? ` (left out: ${[...exclude].length > 5 ? "EU, " : ""}${[...exclude].filter((t) => !EU.includes(t)).join(", ")})` : ""}${changed ? `, ${changed} changed` : ""}`);
  out("AVAILABLE_TERRITORIES", String(live));
}

async function ensureAppInfo(appId) {
  const infos = (await get(`/v1/apps/${appId}/appInfos`)).data;
  const info = infos.find((i) => EDITABLE.has(i.attributes.state || i.attributes.appStoreState)) || infos[0];
  log("app info: categories, name, subtitle, privacy URL");
  await patch(`/v1/appInfos/${info.id}`, { data: { type: "appInfos", id: info.id, relationships: { primaryCategory: rel("appCategories", META.primaryCategory), secondaryCategory: rel("appCategories", META.secondaryCategory) } } });
  const loc = (await get(`/v1/appInfos/${info.id}/appInfoLocalizations`)).data.find((l) => l.attributes.locale === META.locale);
  await patchAttrs("appInfoLocalizations", loc.id, { name: META.name, subtitle: META.subtitle, privacyPolicyUrl: META.privacyPolicyUrl });
  log("age rating: 4+ (no objectionable content)");
  const ard = (await get(`/v1/appInfos/${info.id}/ageRatingDeclaration`)).data;
  const none = ["alcoholTobaccoOrDrugUseOrReferences", "contests", "gamblingSimulated", "gunsOrOtherWeapons", "medicalOrTreatmentInformation",
    "profanityOrCrudeHumor", "sexualContentGraphicAndNudity", "sexualContentOrNudity", "horrorOrFearThemes", "matureOrSuggestiveThemes",
    "violenceCartoonOrFantasy", "violenceRealistic", "violenceRealisticProlongedGraphicOrSadistic"];
  const no = ["gambling", "unrestrictedWebAccess", "lootBox", "messagingAndChat", "parentalControls", "ageAssurance",
    "userGeneratedContent", "advertising", "healthOrWellnessTopics"];
  // Apple keeps adding questions; answer any newly required one with "no" (false, else NONE).
  const attrs = Object.fromEntries([...none.map((k) => [k, "NONE"]), ...no.map((k) => [k, false])]);
  for (let i = 0; i < 40; i++) {
    try { await patchAttrs("ageRatingDeclarations", ard.id, attrs); break; }
    catch (e) {
      const keys = e.errors.map((x) => x.source?.pointer?.split("/").pop()).filter(Boolean);
      if (!keys.length || i === 39) throw e;
      for (const k of keys) {
        if (!(k in attrs)) { attrs[k] = false; console.log(`    (new age-rating question ${k}: answering no)`); }
        else if (attrs[k] === false) attrs[k] = "NONE";
        else throw e;
      }
    }
  }
  await patchAttrs("apps", appId, { contentRightsDeclaration: META.contentRightsDeclaration });
}

/** --replace-in-review: take a version that is still waiting for review out of review, so a
 *  newer build can be submitted instead. Never touches a version already in review or approved. */
async function withdrawWaiting(appId) {
  const subs = (await get(`/v1/reviewSubmissions?filter[app]=${appId}&filter[platform]=IOS&filter[state]=WAITING_FOR_REVIEW`)).data;
  if (!subs.length) return false;
  for (const rs of subs) {
    log("taking the waiting version out of App Review");
    await patchAttrs("reviewSubmissions", rs.id, { canceled: true });
  }
  for (let i = 0; i < 20; i++) {   // the version becomes editable again shortly after
    const vs = (await get(`/v1/apps/${appId}/appStoreVersions?filter[platform]=IOS&limit=10`)).data;
    if (!vs.some((v) => vstate(v) === "WAITING_FOR_REVIEW")) return true;
    await sleep(3000);
  }
  fail("the withdrawn version did not leave review in time — check App Store Connect");
}

async function ensureVersion(appId, version) {
  const vs = (await get(`/v1/apps/${appId}/appStoreVersions?filter[platform]=IOS&limit=50`)).data;
  const live = vs.some((v) => vstate(v) === "READY_FOR_SALE" || vstate(v) === "READY_FOR_DISTRIBUTION");
  const busy = vs.find((v) => ["WAITING_FOR_REVIEW", "IN_REVIEW", "PENDING_DEVELOPER_RELEASE", "PROCESSING_FOR_DISTRIBUTION"].includes(vstate(v)));
  if (busy) fail(`version ${busy.attributes.versionString} is ${vstate(busy)} — wait for it, or remove it from review in App Store Connect`);
  let v = vs.find((x) => EDITABLE.has(vstate(x)));
  const attrs = { versionString: version, copyright: META.copyright, releaseType: META.releaseType };
  if (v) { log(`updating App Store version ${v.attributes.versionString} → ${version}`); v = (await patchAttrs("appStoreVersions", v.id, attrs)).data; }
  else { log(`creating App Store version ${version}`); v = (await post("/v1/appStoreVersions", { data: { type: "appStoreVersions", attributes: { platform: "IOS", ...attrs }, relationships: { app: rel("apps", appId) } } })).data; }
  return { v, first: !live };
}

async function uploadScreenshots(locId) {
  const sets = (await get(`/v1/appStoreVersionLocalizations/${locId}/appScreenshotSets?limit=50`)).data;
  for (const [type, dir] of Object.entries(META.screenshots)) {
    const files = readdirSync(join(STORE, dir)).filter((f) => f.endsWith(".png")).sort();
    const local = files.map((f) => ({ f, buf: readFileSync(join(STORE, dir, f)) }));
    let set = sets.find((s) => s.attributes.screenshotDisplayType === type);
    if (!set) set = (await post("/v1/appScreenshotSets", { data: { type: "appScreenshotSets", attributes: { screenshotDisplayType: type }, relationships: { appStoreVersionLocalization: rel("appStoreVersionLocalizations", locId) } } })).data;
    const remote = (await get(`/v1/appScreenshotSets/${set.id}/appScreenshots?limit=10`)).data;
    if (remote.map((r) => r.attributes.sourceFileChecksum).join() === local.map((l) => md5(l.buf)).join()) { log(`screenshots ${type}: up to date (${local.length})`); continue; }
    log(`screenshots ${type}: uploading ${local.length}`);
    for (const r of remote) await del(`/v1/appScreenshots/${r.id}`);
    for (const { f, buf } of local) {
      const s = (await post("/v1/appScreenshots", { data: { type: "appScreenshots", attributes: { fileName: f, fileSize: buf.length }, relationships: { appScreenshotSet: rel("appScreenshotSets", set.id) } } })).data;
      for (const op of s.attributes.uploadOperations) {
        const headers = Object.fromEntries(op.requestHeaders.map((h) => [h.name, h.value]));
        const r = await fetch(op.url, { method: op.method, headers, body: buf.subarray(op.offset, op.offset + op.length) });
        if (!r.ok) fail(`screenshot upload ${f} → ${r.status}`);
      }
      await patchAttrs("appScreenshots", s.id, { uploaded: true, sourceFileChecksum: md5(buf) });
    }
  }
}

async function production(appId, version, buildNo, submit) {
  const b = await waitBuild(appId, version, buildNo, Number(opt("timeout", 3600)));
  if (opt("replace-in-review") === true && await withdrawWaiting(appId)) out("WITHDRAWN", "previous version taken out of review");
  await ensurePricingAndAvailability(appId);
  await ensureTerritories(appId);
  await ensureAppInfo(appId);
  const { v, first } = await ensureVersion(appId, version);

  log(`attaching build ${version} (${buildNo})`);
  await patch(`/v1/appStoreVersions/${v.id}/relationships/build`, rel("builds", b.id));

  log("version text: description, keywords, URLs" + (first ? "" : ", what's new"));
  const loc = (await get(`/v1/appStoreVersions/${v.id}/appStoreVersionLocalizations`)).data.find((l) => l.attributes.locale === META.locale);
  const wn = opt("whats-new") ? readFileSync(opt("whats-new"), "utf8").trim().slice(0, 4000) : null;
  await patchAttrs("appStoreVersionLocalizations", loc.id, {
    description: text(META.description), keywords: META.keywords, promotionalText: META.promotionalText,
    supportUrl: META.supportUrl, marketingUrl: META.marketingUrl, ...(first || !wn ? {} : { whatsNew: wn }),
  });

  log("App Review contact + notes");
  const rd = await get(`/v1/appStoreVersions/${v.id}/appStoreReviewDetail`, { allow: [404] });
  const rdAttrs = { ...contact(), demoAccountRequired: false, notes: text(META.reviewNotes) };
  if (rd?.data) await patchAttrs("appStoreReviewDetails", rd.data.id, rdAttrs);
  else await post("/v1/appStoreReviewDetails", { data: { type: "appStoreReviewDetails", attributes: rdAttrs, relationships: { appStoreVersion: rel("appStoreVersions", v.id) } } });

  await uploadScreenshots(loc.id);

  out("APP_ID", appId);
  out("APP_STORE_VERSION", `${version} (build ${buildNo})`);
  out("APP_STORE_CONSOLE", `https://appstoreconnect.apple.com/apps/${appId}/distribution/ios/version/inflight`);
  out("APP_STORE_LINK", `https://apps.apple.com/app/id${appId}`);
  if (!submit) { console.log("RESULT: PRODUCTION_STAGED"); return; }

  log("submitting for App Review");
  const open = (await get(`/v1/reviewSubmissions?filter[app]=${appId}&filter[platform]=IOS&filter[state]=READY_FOR_REVIEW,UNRESOLVED_ISSUES`)).data;
  const rs = open[0] || (await post("/v1/reviewSubmissions", { data: { type: "reviewSubmissions", attributes: { platform: "IOS" }, relationships: { app: rel("apps", appId) } } })).data;
  await post("/v1/reviewSubmissionItems", { data: { type: "reviewSubmissionItems", relationships: { reviewSubmission: rel("reviewSubmissions", rs.id), appStoreVersion: rel("appStoreVersions", v.id) } } }, { allow: [409] });
  try { await patchAttrs("reviewSubmissions", rs.id, { submitted: true }); }
  catch (e) { fail(`App Store submission refused: ${e.message}\nOne-time items Apple only lets you set in the web UI (App Privacy, EU trader status) are listed in ios/ops/README.md`); }
  out("APP_REVIEW", "WAITING_FOR_REVIEW — releases automatically after approval");
  console.log("RESULT: SUBMITTED");
}

async function status(appId) {
  const vs = (await get(`/v1/apps/${appId}/appStoreVersions?filter[platform]=IOS&limit=5`)).data;
  for (const v of vs) out(`APP_STORE_${v.attributes.versionString}`, vstate(v));
  const builds = (await get(`/v1/builds?filter[app]=${appId}&sort=-uploadedDate&limit=5&include=preReleaseVersion`));
  const pre = Object.fromEntries((builds.included || []).map((p) => [p.id, p.attributes.version]));
  for (const b of builds.data) out(`BUILD_${pre[b.relationships.preReleaseVersion.data.id]}_(${b.attributes.version})`, `${b.attributes.processingState}${b.attributes.expired ? " expired" : ""}`);
  for (const g of (await get(`/v1/apps/${appId}/betaGroups`)).data) {
    const gname = g.attributes.name.replace(/\W+/g, "_");
    out(`GROUP_${gname}`, g.attributes.isInternalGroup ? "internal" : (g.attributes.publicLink || "no public link yet"));
    for (const t of (await get(`/v1/betaGroups/${g.id}/betaTesters?limit=50`)).data)
      out(`TESTER_${gname}_${t.attributes.email}`, `${t.attributes.state || "?"} (${t.attributes.inviteType || "?"})`);
  }
  out("APP_STORE_LINK", `https://apps.apple.com/app/id${appId}`);
  console.log("RESULT: OK");
}

// ---------- main ----------
try {
  if (!cmd || cmd === "help") { console.log(readFileSync(fileURLToPath(import.meta.url), "utf8").split("\n").slice(1, 15).join("\n")); process.exit(0); }
  const a = await app();
  const version = opt("version"), build = opt("build");
  const needVB = () => { if (!version || !build) fail("--version and --build are required"); };
  switch (cmd) {
    case "check": out("APP_ID", a.id); out("APP_NAME", a.attributes.name); console.log("RESULT: OK"); break;
    case "wait-build": needVB(); await waitBuild(a.id, version, build, Number(opt("timeout", 3600))); console.log("RESULT: BUILD_READY"); break;
    case "testflight": needVB(); await testflight(a.id, version, build, opt("notes") ? readFileSync(opt("notes"), "utf8").trim().slice(0, 4000) : `PiGo Mobile ${version} (${build})`); break;
    case "production": needVB(); await production(a.id, version, build, opt("submit") === true); break;
    case "status": await status(a.id); break;
    case "invite": {
      const g = (await get(`/v1/apps/${a.id}/betaGroups`)).data.find((x) => x.attributes.name === META.beta.internalGroup);
      if (!g) fail(`no group ${META.beta.internalGroup}`);
      for (const t of (await get(`/v1/betaGroups/${g.id}/betaTesters?limit=50`)).data) {
        await post("/v1/betaTesterInvitations", { data: { type: "betaTesterInvitations", relationships: { app: rel("apps", a.id), betaTester: rel("betaTesters", t.id) } } }, { allow: [409, 422] });
        out("INVITED", t.attributes.email);
      }
      console.log("RESULT: OK"); break;
    }
    default: fail(`unknown command ${cmd}`);
  }
} catch (e) { fail(e.message); }
