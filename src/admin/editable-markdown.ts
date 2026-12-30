export function webLink(value: string) {
  try {
    const url = new URL(value);
    if ((url.protocol === "https:" || url.protocol === "http:") && !url.username && !url.password) return url.href;
  } catch {}
  return null;
}

export function escapeHtml(text: string) {
  return text.replace(/[&<>"']/g, (char) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[char]!);
}

const tokens = /\\(?<escaped>[\\`*_\[\]<>])|\[(?<label>(?:\\.|[^\]\\])+)\]\((?:<(?<wrapped>[^<>\s]+)>|(?<target>[^()\s]+))\)|<(?<auto>https?:\/\/[^<>\s]+)>|(?<bare>https?:\/\/[^\s<>\])]+)|`(?<code>[^`]+)`|\*\*(?<bold>.+?)\*\*|__(?<strong>.+?)__|\*(?<italic>[^*]+)\*|(?<!\w)_(?<em>[^_]+)_(?!\w)/gi;

function inline(text: string, depth = 0, allowLinks = true) {
  if (depth > 8) return escapeHtml(text);
  let out = "", end = 0;
  for (const match of text.matchAll(tokens)) {
    const { escaped, label, wrapped, target, auto, bare, code, bold, strong, italic, em } = match.groups!;
    out += escapeHtml(text.slice(end, match.index));
    const bareUrl = bare?.replace(/[.,;!?]+$/, "");
    const destination = wrapped ?? target ?? auto ?? bareUrl;
    const url = allowLinks && destination ? webLink(destination) : null;
    if (url) {
      const description = label ? inline(label, depth + 1, false) : escapeHtml(auto ?? bareUrl ?? url);
      out += `<a href="${escapeHtml(url)}">${description}</a>`;
      if (bare) out += escapeHtml(bare.match(/[.,;!?]+$/)?.[0] ?? "");
    } else if (escaped) out += escapeHtml(escaped);
    else if (code) out += `<code>${escapeHtml(code)}</code>`;
    else if (bold || strong) out += `<strong>${inline(bold ?? strong, depth + 1, allowLinks)}</strong>`;
    else if (italic || em) out += `<em>${inline(italic ?? em, depth + 1, allowLinks)}</em>`;
    else out += escapeHtml(match[0]);
    end = match.index + match[0].length;
  }
  return out + escapeHtml(text.slice(end));
}

export function markdownToEditableHtml(markdown: string) {
  return markdown ? markdown.split(/\r?\n/).map((line) => `<div>${inline(line) || "<br>"}</div>`).join("") : "";
}

function escapeMarkdown(text: string) {
  return text.replaceAll("\u00a0", " ").replace(/[\\`*_\[\]<>]/g, "\\$&");
}

function mark(value: string, delimiter: string) {
  return value.replace(/\S(?:[\s\S]*\S)?/, (text) => `${delimiter}${text}${delimiter}`);
}

export function editableToMarkdown(parent: HTMLElement): string {
  let markdown = "";
  let previousBlock = false;
  Array.from(parent.childNodes).forEach((node, index) => {
    const element = node.nodeType === 1 ? node as HTMLElement : null;
    const tag = element?.tagName;
    const block = tag === "DIV" || tag === "P";
    if (index && (previousBlock || block)) markdown += "\n";
    previousBlock = block;
    if (node.nodeType === 3) markdown += escapeMarkdown(node.textContent ?? "");
    if (!element) return;
    if (tag === "BR") {
      if (node !== parent.lastChild) markdown += "\n";
      return;
    }
    let content = editableToMarkdown(element);
    if (tag === "CODE") content = mark(element.textContent ?? "", "`");
    if (tag === "B" || tag === "STRONG" || /^(bold|[6-9]00)$/.test(element.style.fontWeight)) content = mark(content, "**");
    if (tag === "I" || tag === "EM" || element.style.fontStyle === "italic") content = mark(content, "*");
    const href = tag === "A" && webLink(element.getAttribute("href") ?? "");
    if (href && content.trim()) {
      content = !element.childElementCount && webLink(element.textContent ?? "") === href ? `<${href}>` : `[${content}](<${href}>)`;
    }
    markdown += content;
  });
  return markdown;
}
