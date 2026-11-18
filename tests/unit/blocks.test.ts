import { describe, expect, it } from "vitest";
import { parseBlocks, blockSchemas } from "@/lib/blocks/schema";

describe("page-builder block validation", () => {
  it("parses a valid hero block and applies defaults", () => {
    const { blocks, errors } = parseBlocks([
      { id: "1", type: "hero", config: { heading: { en: "SH!VA" }, buttons: [{ label: { en: "Go" }, href: "/arsenal" }] } },
    ]);
    expect(errors).toEqual([]);
    expect(blocks[0]).toMatchObject({ type: "hero", config: { showTerminal: true, buttons: [{ variant: "primary" }] } });
  });

  it("drops unknown block types instead of rendering them", () => {
    const { blocks, errors } = parseBlocks([{ id: "x", type: "raw_html", config: { html: "<script>alert(1)</script>" } }]);
    expect(blocks).toHaveLength(0);
    expect(errors[0]).toMatch(/Unknown block type/);
  });

  it("rejects javascript: and protocol-relative links in buttons", () => {
    for (const href of ["javascript:alert(1)", "//evil.example", "/admin/users", "data:text/html,hi"]) {
      const res = blockSchemas.cta.safeParse({ heading: { en: "x" }, button: { label: { en: "x" }, href } });
      expect(res.success, href).toBe(false);
    }
  });

  it("rejects malformed localized maps", () => {
    const res = blockSchemas.paragraph.safeParse({ text: { english: "x" } });
    expect(res.success).toBe(false);
  });

  it("caps hero buttons at three", () => {
    const b = { label: { en: "x" }, href: "/" };
    expect(blockSchemas.hero.safeParse({ heading: { en: "x" }, buttons: [b, b, b, b] }).success).toBe(false);
  });

  it("handles a non-array revision payload", () => {
    expect(parseBlocks({ not: "array" }).errors).toHaveLength(1);
  });
});
