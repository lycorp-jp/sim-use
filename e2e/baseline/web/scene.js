// SPDX-License-Identifier: Apache-2.0
// The answers come from layout and event handlers, never from accessibility.

const TAPPABLE = ["button", "link", "checkbox", "input"];

let count = 0;

function send(path, body) {
  // A simple request, so that the frame of another origin can send it too.
  fetch(`/${path}`, { method: "POST", mode: "no-cors", keepalive: true, body: JSON.stringify(body) });
}

function* marked(root) {
  for (const element of root.querySelectorAll("*")) {
    if (element.dataset.id) yield element;
    if (element.shadowRoot) yield* marked(element.shadowRoot);
  }
}

function collect(root) {
  return [...marked(root)].map((element) => {
    const box = element.getBoundingClientRect();
    const { id, role, name, expect, input } = element.dataset;
    return {
      id, role,
      name: name ?? element.getAttribute("aria-label") ?? element.getAttribute("alt") ?? element.textContent,
      frame: [box.x, box.y, box.width, box.height],
      expect: expect ?? "listed",
      tappable: TAPPABLE.includes(role),
      input: input ?? null,
      tags: ["web"],
    };
  });
}

function target(event) {
  return event.composedPath().find((node) => node.dataset?.id && TAPPABLE.includes(node.dataset.role))?.dataset.id;
}

function listen(root) {
  const now = () => Date.now() / 1000;
  root.addEventListener("click", (event) => {
    if (event.target.closest?.("a")) event.preventDefault();
    const id = target(event);
    if (id) send("event", { id, time: now() });
  }, true);
  // iOS sends no click for a touch that nothing handles.
  root.addEventListener("pointerup", (event) => { if (!target(event)) send("event", { time: now() }); }, true);
  // iOS sends a click to an element without a role only if it has a handler.
  for (const element of marked(root)) element.addEventListener("click", () => {});
  root.addEventListener("input", (event) => {
    const { id } = event.target.dataset;
    if (event.target.type === "text") send("event", { id, value: event.target.value, seq: ++count, time: now() });
  }, true);
}
