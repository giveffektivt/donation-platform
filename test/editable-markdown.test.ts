import { markdownToEditableHtml } from "src/admin/editable-markdown";
import { expect, test } from "vitest";

test("Rendered transfer notes preserve formatted document links without interpreting raw HTML or unsafe URLs", () => {
  const html = markdownToEditableHtml('**Bilag**\n[PDF](<https://example.org/doc?a=1&b=2>)\n[Ukendt](javascript:alert(1))\n<img src=x onerror=alert(1)>');
  expect(html).toContain('<div><strong>Bilag</strong></div><div><a href="https://example.org/doc?a=1&amp;b=2">PDF</a></div>');
  expect(html).toContain('&lt;img src=x onerror=alert(1)&gt;');
  expect(html.match(/<a\b/g)).toHaveLength(1);
  expect(html).not.toContain('<img');
});
