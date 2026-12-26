//! Codex transcript usage: the calls a rollout meters and the provider they run on.
use crate::{
    number,
    transcript::{live::timestamp, metering},
    Log, Usage,
};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

/// A metered reply can be followed by a cumulative count on a later read.
#[derive(Clone, Deserialize, Serialize)]
pub(crate) struct MeteredReply {
    raw: Usage,
    total: Option<Usage>,
    event: metering::Event,
}

fn read_usage(value: &Value) -> Option<Usage> {
    Some(Usage {
        input: value["input_tokens"].as_u64()?,
        output: value["output_tokens"].as_u64()?,
        read: number(value, "cached_input_tokens"),
        write: number(value, "cache_write_input_tokens"),
        reasoning: number(value, "reasoning_output_tokens"),
    })
}

fn exclusive_usage(raw: Usage) -> Usage {
    Usage {
        input: raw.input.saturating_sub(raw.read.saturating_add(raw.write)),
        output: raw.output.saturating_sub(raw.reasoning),
        ..raw
    }
}

fn context_window(value: &Value) -> Option<u64> {
    value["model_context_window"].as_u64().filter(|n| *n > 0)
}

impl Log {
    /// Keeps the model provider a rollout's own `session_meta` names, so its
    /// calls carry it as their route (`codex_model`): `openai` and none are
    /// OpenAI's own service; `ollama`, `lmstudio` and `oss` run on this
    /// computer; any other id is a provider configured in `config.toml`.
    pub fn note_codex_provider(&mut self, value: &Value) {
        if value["type"] != "session_meta" {
            return;
        }
        let payload = &value["payload"];
        let own = match self.live.session_id.as_deref() {
            Some(session) => payload["id"].as_str() == Some(session),
            None => true,
        };
        if own {
            self.source_state["provider"] =
                json!(payload["model_provider"].as_str().unwrap_or("openai"));
        }
    }

    /// Whether the rollout's provider is known, or a read resuming past its
    /// first line has to look at it (`note_codex_provider`).
    pub fn codex_provider_known(&self) -> bool {
        self.source_state["provider"].is_string()
    }

    /// The model a call is recorded under: `<model>#<provider>` when the
    /// provider is not OpenAI's own service, so pricing can tell a relay or a
    /// local server from OpenAI (`pricing::model_for`).
    fn codex_model(&self, reported: Option<&str>) -> String {
        let model = reported.unwrap_or(&self.model);
        if model == "Unknown" {
            return String::new();
        }
        match self.source_state["provider"].as_str() {
            Some(provider) if !provider.is_empty() && provider != "openai" => {
                format!("{model}#{provider}")
            }
            _ => model.to_owned(),
        }
    }

    pub fn meter_codex_call(&mut self, value: &Value) {
        self.note_codex_provider(value);
        let payload = &value["payload"];
        if value["type"] == "event_msg" && payload["type"] == "token_count" {
            // Copied history still establishes the legacy counter baseline.
            self.meter_codex_count(value, &payload["info"]);
            return;
        }
        if self.live.inherited(value) {
            return;
        }
        if value["type"] == "token_usage_record" {
            self.meter_codex_response(value, payload);
            return;
        }
        if codex_request_side(value) {
            self.call_timing.request_at[0] =
                timestamp(&value["timestamp"]).or(self.call_timing.request_at[0]);
        }
        if value["type"] == "response_item" {
            let tool = match payload["type"].as_str() {
                Some("function_call" | "custom_tool_call") => payload["name"].as_str(),
                Some("local_shell_call") => Some("shell"),
                Some("web_search_call") => Some("web_search"),
                _ => None,
            };
            if let Some(tool) = tool {
                self.pending_tools.push(tool.to_owned());
            }
        }
    }

    fn meter_codex_response(&mut self, value: &Value, payload: &Value) {
        if matches!(
            (self.live.session_id.as_deref(), crate::transcript::text(&payload["thread_id"])),
            (Some(own), Some(thread)) if own != thread
        ) {
            return;
        }
        let Some(at) = timestamp(&value["timestamp"]) else {
            return;
        };
        let duration_ms = self.call_timing.since_request(0, at);
        let Some(raw) = read_usage(&payload["usage"]) else {
            self.call_timing.replies.push(duration_ms);
            self.call_timing.request_at[0] = Some(at);
            return;
        };
        if raw.input == 0 && raw.output == 0 {
            return;
        }
        let key = if let Some(id) = crate::transcript::text(&payload["response_id"]) {
            if !self.codex_response_ids.insert(id.to_owned()) {
                return;
            }
            metering::event_key(id)
        } else {
            self.codex_offset_key()
        };
        self.call_timing.request_at[0] = Some(at);
        let event = metering::Event {
            key,
            model: self.codex_model(crate::transcript::text(&payload["model"])),
            at,
            usage: exclusive_usage(raw),
            context_window: context_window(payload),
            tools: std::mem::take(&mut self.pending_tools),
            duration_ms,
        };
        self.codex_replies.push(MeteredReply {
            raw,
            total: read_usage(&payload["thread_token_usage"]),
            event: event.clone(),
        });
        self.record_codex_call(value, event);
    }

    fn meter_codex_count(&mut self, value: &Value, info: &Value) {
        let Some(next) = read_usage(&info["total_token_usage"]) else {
            return;
        };
        let last = read_usage(&info["last_token_usage"]);
        let previous = self.meter_codex.replace(next);
        let reset = previous
            .is_some_and(|p| next.input < p.input || next.output < p.output || next.read < p.read);
        let delta = if let Some(previous) = previous.filter(|_| !reset) {
            Usage {
                input: next.input.saturating_sub(previous.input),
                output: next.output.saturating_sub(previous.output),
                read: next.read.saturating_sub(previous.read),
                write: next.write.saturating_sub(previous.write),
                reasoning: next.reasoning.saturating_sub(previous.reasoning),
            }
        } else {
            last.unwrap_or(next)
        };
        if delta.input == 0 && delta.output == 0 {
            return;
        }
        let replies = std::mem::take(&mut self.call_timing.replies);
        let pending = std::mem::take(&mut self.codex_replies);
        let Some(at) = timestamp(&value["timestamp"]) else {
            return;
        };
        if self.live.inherited(value) {
            return;
        }
        let window = context_window(info);
        let baseline = next.checked_sub(delta);
        // The count often repeats the last reply exactly, even when the
        // thread totals have diverged (e.g. after compaction or a retry).
        let last_match = pending
            .iter()
            .enumerate()
            .filter(|(_, reply)| {
                Some(reply.raw) == last
                    || (last.is_none() && reply.total.is_none() && reply.raw == delta)
            })
            .max_by_key(|(index, reply)| (reply.total == Some(next), *index))
            .map(|(index, _)| index);
        let one_reply = last_match.is_some_and(|index| pending[index].raw == delta);
        let exact_sum = last.is_none()
            && pending.iter().all(|reply| reply.total.is_none())
            && pending
                .iter()
                .try_fold(delta, |left, reply| left.checked_sub(reply.raw))
                == Some(Usage::default());
        let mut remaining = delta;
        for (index, mut reply) in pending.into_iter().enumerate() {
            let within = baseline.zip(reply.total).is_some_and(|(start, end)| {
                next.checked_sub(end).is_some()
                    && end
                        .checked_sub(reply.raw)
                        .and_then(|before| before.checked_sub(start))
                        .is_some()
            });
            let matches = Some(index) == last_match || (!one_reply && (within || exact_sum));
            if matches {
                if let Some(rest) = remaining.checked_sub(reply.raw) {
                    remaining = rest;
                    if reply.event.context_window.is_none() && window.is_some() {
                        reply.event.context_window = window;
                        self.meter_events
                            .insert(reply.event.key.clone(), reply.event);
                    }
                }
            }
        }
        if remaining.input == 0 && remaining.output == 0 {
            return;
        }
        let duration_ms = match replies.as_slice() {
            [took] => *took,
            _ => None,
        };
        let event = metering::Event {
            key: self.codex_offset_key(),
            model: self.codex_model(None),
            at,
            usage: exclusive_usage(remaining),
            context_window: window,
            tools: std::mem::take(&mut self.pending_tools),
            duration_ms,
        };
        self.record_codex_call(value, event);
    }

    fn codex_offset_key(&self) -> String {
        metering::event_key(&format!("o{}", self.meter_line_start))
    }

    fn record_codex_call(&mut self, value: &Value, event: metering::Event) {
        let counted = event.usage;
        self.usage.add(counted);
        let index = self
            .turns
            .back()
            .and_then(|entry| entry["index"].as_u64())
            .unwrap_or(0)
            + 1;
        self.push_turn(json!({"id":format!("{}:{index}",self.id),"index":index,"timestamp":value["timestamp"],"input":counted.input,"output":counted.output+counted.reasoning,"cache":counted.read+counted.write,"context":null,"message":null}));
        self.live.note_usage(value);
        self.meter_events.insert(event.key.clone(), event);
    }

    pub fn parse_codex(&mut self, value: &Value) {
        let payload = &value["payload"];
        // A turn starts at its task_started event and a compacted record marks a
        // compaction; a fork's copied history marks neither.
        let at = || timestamp(&value["timestamp"]);
        if !self.live.inherited(value) {
            if value["type"] == "compacted" {
                self.mark(at(), metering::MarkKind::Compaction);
            } else if value["type"] == "event_msg" && payload["type"] == "task_started" {
                self.mark_prompt(at(), None);
            }
        }
        match value["type"].as_str() {
            Some("session_meta") => {
                if let Some(id) = payload["id"].as_str() {
                    self.observed = true;
                    let owned = self.live.session_id.as_deref().unwrap_or(id);
                    self.id = owned.into();
                }
                if payload["id"].as_str() == self.live.session_id.as_deref() {
                    self.cwd = payload["cwd"].as_str().map(str::to_owned);
                    self.client = crate::naming::clients::codex_client(
                        payload["source"].as_str(),
                        payload["originator"].as_str(),
                    );
                    // A spawned agent is named by its path, else its nickname
                    // (agent-hud-native-open CodexTranscript.agentPath, agentName).
                    let spawn = &payload["source"]["subagent"]["thread_spawn"];
                    let path = crate::transcript::text(&spawn["agent_path"]).map(|path| {
                        path.trim_end_matches('/')
                            .rsplit('/')
                            .next()
                            .unwrap_or(path)
                            .to_owned()
                    });
                    let nickname = crate::transcript::text(&spawn["agent_nickname"])
                        .or_else(|| crate::transcript::text(&payload["agent_nickname"]))
                        .map(str::to_owned);
                    if let Some(name) = path.or(nickname) {
                        self.naming.agent(&name);
                    }
                }
            }
            Some("turn_context") => {
                if let Some(model) = payload["model"].as_str() {
                    self.model = model.into();
                }
            }
            Some("event_msg") if payload["type"] == "user_message" => {
                if let Some(text) = payload["message"].as_str() {
                    self.title_from(text);
                }
            }
            // Current rollouts record a prompt only as a completed UserMessage
            // item of text and image parts; its first text part that gives a
            // title names the session.
            Some("event_msg")
                if payload["type"] == "item_completed"
                    && payload["item"]["type"] == "UserMessage" =>
            {
                for part in payload["item"]["content"].as_array().into_iter().flatten() {
                    if part["type"] == "text" {
                        if let Some(text) = part["text"].as_str() {
                            self.title_from(text);
                        }
                    }
                }
            }
            _ => {}
        }
    }
}

/// A line written before a reply's request goes out: a turn's start, the
/// person's message, or a tool's result.
fn codex_request_side(value: &Value) -> bool {
    let payload = &value["payload"];
    match (value["type"].as_str(), payload["type"].as_str()) {
        (Some("event_msg"), Some("task_started" | "user_message")) => true,
        (Some("event_msg"), Some("item_completed")) => payload["item"]["type"] == "UserMessage",
        (
            Some("response_item"),
            Some("function_call_output" | "custom_tool_call_output" | "local_shell_call_output"),
        ) => true,
        (Some("response_item"), Some("message")) => payload["role"] == "user",
        _ => false,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn response(at: &str, id: &str, usage: Value) -> Value {
        json!({"type":"token_usage_record","timestamp":at,"payload":{"response_id":id,"usage":usage}})
    }

    fn count(at: &str, total: Value, last: Value) -> Value {
        json!({"type":"event_msg","timestamp":at,"payload":{"type":"token_count","info":{
            "total_token_usage":total,"last_token_usage":last,"model_context_window":475_000
        }}})
    }

    fn tokens(input: u64, output: u64) -> Value {
        json!({"input_tokens":input,"output_tokens":output})
    }

    fn parse(log: &mut Log, line: &Value) {
        log.meter_line_start += 1000;
        log.parse(line);
    }

    #[test]
    fn a_compaction_response_counts_even_when_the_legacy_counter_excludes_it() {
        let at = "2026-10-11T08:00:00Z";
        let mut log = Log::new("rollout.jsonl".into(), "codex");
        parse(&mut log, &count(at, tokens(200, 30), tokens(200, 30)));
        parse(&mut log, &response(at, "compact", tokens(100, 50)));
        parse(&mut log, &json!({"type":"compacted","timestamp":at}));
        parse(&mut log, &response(at, "reply", tokens(70, 5)));
        parse(&mut log, &count(at, tokens(270, 35), tokens(70, 5)));
        assert_eq!(log.meter_events.len(), 3);
        assert_eq!(
            log.meter_events[&metering::event_key("compact")]
                .usage
                .total(),
            150
        );
        assert_eq!(log.usage.total(), 455);
    }

    #[test]
    fn a_response_uses_its_own_model_and_time_even_when_the_count_crosses_midnight() {
        let at = "2026-10-28T15:59:57.035Z";
        let used = json!({"input_tokens":44_000,"cached_input_tokens":43_000,
            "cache_write_input_tokens":100,"output_tokens":95,"reasoning_output_tokens":30});
        let mut usage_record = response(at, "midnight", used.clone());
        usage_record["payload"]["model"] = json!("gpt-6.1-sol");
        let mut log = Log::new("rollout.jsonl".into(), "codex");
        parse(&mut log, &usage_record);
        parse(
            &mut log,
            &count("2026-10-28T16:00:03.371Z", used.clone(), used),
        );
        let event = &log.meter_events[&metering::event_key("midnight")];
        assert_eq!(log.meter_events.len(), 1);
        assert_eq!(event.at, metering::date_ms(at).unwrap());
        assert_eq!(event.model, "gpt-6.1-sol");
        assert_eq!(
            event.usage,
            Usage {
                input: 900,
                output: 65,
                read: 43_000,
                write: 100,
                reasoning: 30
            }
        );
    }

    #[test]
    fn mixed_rollouts_keep_legacy_deltas_and_remember_response_ids_across_reads() {
        let at = "2026-11-18T08:00:00Z";
        let mut log = Log::new("rollout.jsonl".into(), "codex");
        parse(&mut log, &count(at, tokens(10, 1), tokens(10, 1)));
        let mut first = response(at, "first", tokens(30, 2));
        first["payload"]["thread_token_usage"] = tokens(40, 3);
        parse(&mut log, &first);
        let mut second = response(at, "second", tokens(40, 3));
        second["payload"]["thread_token_usage"] = tokens(80, 6);
        parse(&mut log, &second);

        let mut log: Log = serde_json::from_value(serde_json::to_value(log).unwrap()).unwrap();
        // The count rolls up both replies and a legacy call of its own.
        parse(&mut log, &count(at, tokens(100, 10), tokens(20, 4)));
        parse(&mut log, &first);
        parse(&mut log, &count(at, tokens(150, 15), Value::Null));
        assert_eq!(log.usage.total(), 165);
        assert_eq!(log.turns.len(), 5);
        assert_eq!(
            log.meter_events.len(),
            4,
            "two context updates and two fallback calls"
        );
        assert_eq!(
            log.meter_events[&metering::event_key("first")].context_window,
            Some(475_000)
        );
    }
}
