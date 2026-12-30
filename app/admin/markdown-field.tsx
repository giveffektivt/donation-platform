"use client";

import { useEffect, useLayoutEffect, useRef, useState } from "react";
import { editableToMarkdown, escapeHtml, markdownToEditableHtml, webLink } from "src/admin/editable-markdown";

type Format = "bold" | "italic";

function rawLink(area: HTMLTextAreaElement) {
  for (const match of area.value.matchAll(/\[((?:\\.|[^\]\\])+)\]\((?:<[^>\n]+>|[^()\s]+)\)|<(https?:\/\/[^<>\s]+)>/gi)) {
    const start = match.index, end = start + match[0].length;
    if (area.selectionStart >= start && area.selectionStart < end && area.selectionEnd <= end) {
      return { start, end, text: match[1] ?? match[2] };
    }
  }
  return null;
}

function rawMarks(area: HTMLTextAreaElement, format: Format) {
  const { value, selectionStart: start, selectionEnd: end } = area;
  const delimiter = format === "bold" ? "**" : "*";
  const selected = value.slice(start, end);
  const inner = format === "italic" ? /^\*([^*][\s\S]*?)\*$/.exec(selected)?.[1] : /^\*\*([\s\S]+)\*\*$/.exec(selected)?.[1];
  if (inner) return { start, end, text: inner };
  const width = delimiter.length;
  if (value.slice(start - width, start) === delimiter && value.slice(end, end + width) === delimiter &&
      (format === "bold" || (value[start - 2] !== "*" && value[end + 1] !== "*"))) {
    return { start: start - width, end: end + width, text: selected };
  }
  return null;
}

export function MarkdownField({ name, label, value, labelledBy }: {
  name: string; label: string; value: string | null; labelledBy?: string;
}) {
  const id = `transfer-${name}`;
  const editor = useRef<HTMLDivElement>(null);
  const raw = useRef<HTMLTextAreaElement>(null);
  const draft = useRef(value ?? "");
  const rendered = useRef<string | null>(null);
  const savedRange = useRef<Range | null>(null);
  const [markdownValue, setMarkdownValue] = useState(value ?? "");
  const [source, setSource] = useState(false);
  const [bold, setBold] = useState(false);
  const [italic, setItalic] = useState(false);
  const [linked, setLinked] = useState(false);
  const [link, setLink] = useState<string | null>(null);
  const labelId = labelledBy ?? `${id}-label`;

  function currentRange() {
    const selection = document.getSelection();
    if (!selection?.rangeCount) return null;
    const range = selection.getRangeAt(0);
    return editor.current?.contains(range.commonAncestorContainer) ? range : null;
  }

  function anchorAt(range: Range | null) {
    const node = range?.commonAncestorContainer;
    const anchor = (node instanceof Element ? node : node?.parentElement)?.closest("a");
    return anchor && editor.current?.contains(anchor) ? anchor : null;
  }

  function updateRichTools(range: Range | null) {
    setBold(document.queryCommandState("bold"));
    setItalic(document.queryCommandState("italic"));
    setLinked(!!anchorAt(range));
  }

  function updateRawTools(area: HTMLTextAreaElement) {
    setBold(!!rawMarks(area, "bold"));
    setItalic(!!rawMarks(area, "italic"));
    setLinked(!!rawLink(area));
  }

  useLayoutEffect(() => {
    if (source && raw.current) {
      raw.current.value = draft.current;
      updateRawTools(raw.current);
    }
    if (!source && editor.current && rendered.current !== draft.current) {
      editor.current.innerHTML = markdownToEditableHtml(draft.current);
      rendered.current = draft.current;
      savedRange.current = null;
    }
  }, [source]);

  useEffect(() => {
    if (source) return;
    function selectionChanged() {
      const range = currentRange();
      if (!range) return;
      savedRange.current = range.cloneRange();
      updateRichTools(range);
    }
    document.addEventListener("selectionchange", selectionChanged);
    return () => document.removeEventListener("selectionchange", selectionChanged);
  }, [source]);

  function store(markdown: string) {
    draft.current = markdown;
    setMarkdownValue(markdown);
  }

  function sync() {
    if (!editor.current) return;
    const markdown = editableToMarkdown(editor.current);
    rendered.current = markdown;
    store(markdown);
  }

  function restoreRich(forced?: Range) {
    const area = editor.current;
    if (!area) return;
    const range = forced ?? currentRange()?.cloneRange() ?? savedRange.current;
    area.focus();
    const selection = document.getSelection();
    if (selection && range && area.contains(range.commonAncestorContainer)) {
      selection.removeAllRanges();
      selection.addRange(range);
    }
  }

  function execute(command: string, value?: string, forced?: Range) {
    restoreRich(forced);
    if (document.execCommand(command, false, value)) sync();
    updateRichTools(currentRange());
  }

  function replaceRaw(area: HTMLTextAreaElement, start: number, end: number, text: string, inset = 0, length = text.length) {
    if (area.value.length - (end - start) + text.length > area.maxLength) return;
    area.focus();
    area.setSelectionRange(start, end);
    if (!document.execCommand("insertText", false, text)) area.setRangeText(text, start, end);
    area.setSelectionRange(start + inset, start + inset + length);
    store(area.value);
    updateRawTools(area);
  }

  function toggleFormat(format: Format) {
    if (!source) return execute(format);
    const area = raw.current;
    if (!area) return;
    const unwrapped = rawMarks(area, format);
    if (unwrapped) return replaceRaw(area, unwrapped.start, unwrapped.end, unwrapped.text);
    const text = area.value.slice(area.selectionStart, area.selectionEnd) || "tekst";
    const delimiter = format === "bold" ? "**" : "*";
    replaceRaw(area, area.selectionStart, area.selectionEnd, `${delimiter}${text}${delimiter}`, delimiter.length, text.length);
  }

  function insertLink(href: string) {
    if (source) {
      const area = raw.current;
      if (!area) return;
      const text = area.value.slice(area.selectionStart, area.selectionEnd);
      const label = text.replace(/[\\[\]]/g, "\\$&");
      const markdown = text ? `[${label}](<${href}>)` : `<${href}>`;
      return replaceRaw(area, area.selectionStart, area.selectionEnd, markdown, text ? 1 : markdown.length, text ? label.length : 0);
    }
    const range = currentRange() ?? savedRange.current;
    if (range && !range.collapsed) execute("createLink", href);
    else execute("insertHTML", `<a href="${escapeHtml(href)}">${escapeHtml(href)}</a>`);
  }

  function closeLink() {
    setLink(null);
    if (source) raw.current?.focus();
    else restoreRich();
  }

  function toggleLink() {
    if (link !== null) return closeLink();
    if (source && raw.current) {
      const existing = rawLink(raw.current);
      if (existing) return replaceRaw(raw.current, existing.start, existing.end, existing.text);
    } else {
      const range = currentRange() ?? savedRange.current;
      const anchor = anchorAt(range);
      if (anchor) {
        const removal = document.createRange();
        removal.selectNodeContents(anchor);
        return execute("unlink", undefined, removal);
      }
      savedRange.current = range?.cloneRange() ?? null;
    }
    setLink("");
  }

  function applyLink() {
    const href = webLink(link?.trim() ?? "");
    if (!href) return;
    insertLink(href);
    setLink(null);
  }

  function shortcuts(event: React.KeyboardEvent) {
    const key = event.key.toLowerCase();
    if ((event.ctrlKey || event.metaKey) && !event.altKey && !event.shiftKey && (key === "b" || key === "i")) {
      event.preventDefault();
      toggleFormat(key === "b" ? "bold" : "italic");
    }
  }

  return (
    <div className="transfer-markdown">
      {!labelledBy && <span id={labelId}>{label}</span>}
      <div className="transfer-markdown-editor">
        <div className="transfer-markdown-tools" role="group" aria-label={`${label} · Markdown`}>
          <button type="button" className="quiet" onMouseDown={(event) => event.preventDefault()} onClick={() => toggleFormat("bold")}
            aria-label="Fed tekst" aria-pressed={bold} aria-keyshortcuts="Control+B Meta+B"><strong>B</strong></button>
          <button type="button" className="quiet" onMouseDown={(event) => event.preventDefault()} onClick={() => toggleFormat("italic")}
            aria-label="Kursiv" aria-pressed={italic} aria-keyshortcuts="Control+I Meta+I"><em>I</em></button>
          <button type="button" className="quiet" onMouseDown={(event) => event.preventDefault()} onClick={toggleLink}
            aria-expanded={link !== null} aria-controls={`${id}-link`}>{linked && link === null ? "Fjern link" : "Indsæt link"}</button>
          <button type="button" className="quiet markdown-mode" aria-pressed={source} onClick={() => {
            setLink(null);
            setBold(false);
            setItalic(false);
            setLinked(false);
            setSource(!source);
          }}>{source ? "Render Markdown" : "Vis Markdown"}</button>
        </div>
        {link !== null && (
          <div className="transfer-markdown-link" id={`${id}-link`}>
            <input autoFocus type="url" aria-label="Linkadresse" placeholder="https://" value={link}
              onChange={(event) => setLink(event.target.value)} onKeyDown={(event) => {
                if (event.key === "Enter") { event.preventDefault(); applyLink(); }
                if (event.key === "Escape") { event.preventDefault(); event.stopPropagation(); closeLink(); }
              }} />
            <button className="quiet" type="button" onClick={applyLink} disabled={!webLink(link.trim())}>Indsæt</button>
            <button className="quiet" type="button" onClick={closeLink}>Annullér</button>
          </div>
        )}
        <div ref={editor} className="transfer-markdown-content" contentEditable={!source} hidden={source}
          role="textbox" aria-multiline="true" aria-labelledby={labelId} onInput={sync}
          onClick={(event) => {
            const anchor = event.target instanceof Element ? event.target.closest("a") : null;
            if (!anchor) return;
            event.preventDefault();
            if (event.ctrlKey || event.metaKey) {
              const href = webLink(anchor.getAttribute("href") ?? "");
              if (href) window.open(href, "_blank", "noopener,noreferrer");
            }
          }}
          onDrop={(event) => event.preventDefault()} onKeyDown={shortcuts} onPaste={(event) => {
            event.preventDefault();
            const text = event.clipboardData.getData("text/plain");
            const href = webLink(text.trim());
            if (href && text.trim() && !/\s/.test(text.trim())) insertLink(href);
            else if (text) execute("insertText", text);
          }} />
        <textarea ref={raw} hidden={!source} aria-labelledby={labelId} maxLength={10000} rows={3}
          onSelect={(event) => updateRawTools(event.currentTarget)} onKeyDown={shortcuts} onChange={(event) => {
            store(event.currentTarget.value);
            updateRawTools(event.currentTarget);
          }} />
        <input type="hidden" name={name} value={markdownValue} />
      </div>
    </div>
  );
}
