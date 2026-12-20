// One in-flight job. A newer edit cancels old work, including a busy WASM
// instance. A completed worker can serve the next edit without recompiling.
export function jobs(url, finish, fail) {
    let worker, deadline, token = 0;
    function cancel() {
        clearTimeout(deadline);
        deadline = undefined;
        worker?.terminate();
        worker = undefined;
        token++;
    }
    function run(request) {
        if (deadline !== undefined) cancel();
        const current = ++token;
        function reject() {
            if (current !== token) return;
            cancel();
            fail();
        }
        try {
            worker ??= new Worker(url, { type: "module" });
            worker.onerror = reject;
            worker.onmessage = ({ data }) => {
                if (current !== token) return;
                if (data.kind === "ready") {
                    if (!data.ok) reject();
                    return;
                }
                if (current !== data.token) return;
                clearTimeout(deadline);
                deadline = undefined;
                finish({ ...data, revision: request.revision });
            };
            deadline = setTimeout(reject, 8000);
            worker.postMessage({ ...request, token: current });
        } catch { reject(); }
    }
    return { run, cancel };
}

export function prompt(form, input, accept) {
    form.addEventListener("submit", event => {
        event.preventDefault();
        if (accept(input.value.trim().toLowerCase())) input.value = "";
    });
    if (matchMedia("(min-width: 851px) and (pointer: fine)").matches &&
        document.activeElement === document.body && !location.hash) input.focus({ preventScroll: true });
}

// @big_o {"function":"controls::copy","id":"readme_copy","n":"text bytes","work":"clipboard bytes","model":"O(n)"}
export async function copy(button, text, feedback) {
    const label = button.textContent;
    try {
        await navigator.clipboard.writeText(text);
        button.textContent = "Copied";
        setTimeout(() => { button.textContent = label; }, 1400);
    } catch {
        feedback.textContent = "Clipboard access was blocked. Select the text or use Download in the full converter.";
    }
}
