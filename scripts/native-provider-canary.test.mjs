import { expect, it } from "vitest";
import {
	nativeApprovedBrowserActionFollowupSse,
	nativeApprovedBrowserActionToolCallSse,
	nativeProviderCanaryModel,
} from "./native-provider-canary.mjs";

function dataEvents(stream) {
	return stream.trimEnd().split("\n\n").map(event => event.replace(/^data: /, ""));
}

it("sends the approved browser action with the configured deterministic model", () => {
	const actionUrl = "http://127.0.0.1:43125/approved-action";
	const [callData, finishData, done] = dataEvents(nativeApprovedBrowserActionToolCallSse(actionUrl));
	const call = JSON.parse(callData);
	const finish = JSON.parse(finishData);

	expect(call.model).toBe(nativeProviderCanaryModel);
	expect(call.choices[0].delta.tool_calls[0].function).toMatchObject({
		name: "browser.open-tab",
		arguments: JSON.stringify({ input: actionUrl }),
	});
	expect(finish).toMatchObject({
		id: call.id,
		model: nativeProviderCanaryModel,
		choices: [{ finish_reason: "tool_calls" }],
	});
	expect(done).toBe("[DONE]");

	const [followupData, followupDone] = dataEvents(nativeApprovedBrowserActionFollowupSse("Opened the approved tab."));
	expect(JSON.parse(followupData)).toMatchObject({
		model: nativeProviderCanaryModel,
		choices: [{ delta: { content: "Opened the approved tab." }, finish_reason: "stop" }],
	});
	expect(followupDone).toBe("[DONE]");
});
