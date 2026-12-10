import { test } from "node:test";
import assert from "node:assert/strict";
import { bodyText } from "./imessage.ts";

function typedstream(s: string): Uint8Array {
  const text = Buffer.from(s, "utf8");
  const len = text.length < 0x80 ? Buffer.from([text.length]) : Buffer.concat([Buffer.from([0x81]), Buffer.from([text.length & 0xff, text.length >> 8])]);
  return Buffer.concat([Buffer.from("\x04\x0bstreamtyped\x81\xe8\x03\x84\x01@\x84\x84\x84\x12NSAttributedString\x00\x84\x84\x08NSObject\x00\x85\x92\x84\x84\x84\x08NSString\x01\x94\x84\x01+", "latin1"), len, text, Buffer.from("\x86\x84\x02iI", "latin1")]);
}

test("reads a text message's words from attributedBody", () => {
  assert.equal(bodyText(typedstream("What's on my calendar today?")), "What's on my calendar today?");
  const long = "x".repeat(300) + " ✨";
  assert.equal(bodyText(typedstream(long)), long);
  assert.equal(bodyText(null), "");
});
