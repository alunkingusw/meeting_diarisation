# LangChain, LangGraph, Storage, and Retrieval Map

This guide describes the current implementation. The three-specialist query-agent design is now
implemented in the backend and tracked in the [NLP agent roadmap](roadmap.md). Phase 6 (evaluation,
rollout, and documentation) remains the roadmap work still to complete.

A LangGraph node is a step in a workflow. A LangChain tool is a typed callable that an agent may
invoke, while application code supplies identity, authorization, and source scope outside
model-generated arguments.

## At A Glance

| Concern | Main implementation | Storage / model boundary |
| --- | --- | --- |
| LangChain integrations | [`backend/transcript_rag`](../backend/transcript_rag), [`backend/project_rag`](../backend/project_rag), and [`backend/engine/specialists.py`](../backend/engine/specialists.py) | `Document`, `Embeddings`, Chroma adapters, and read-only source tools |
| Email-agent workflows | [`app/llm`](../services/email-agent/app/llm) | LangGraph `StateGraph`; mostly deterministic API calls |
| Project RAG (GitHub/Trello) | [`query_service.py`](../backend/project_rag/services/query_service.py) | Postgres records plus Chroma embeddings |
| Meeting transcript RAG | [`indexer.py`](../backend/transcript_rag/indexer.py) | Chroma via LangChain `Chroma` and local SentenceTransformer embeddings |
| Backend LangGraph workflows | [`backend/engine`](../backend/engine) | Unified source routing, specialist retrieval, report orchestration |

The specialists use LangChain agents with `ChatOllama`. Legacy/direct Ollama answer generation also
exists through [`ollama_client.py`](../backend/llm/ollama_client.py). Email command parsing and
email workflows use explicit, validated application paths. LangGraph supplies backend parent
workflow state and graph execution.

## LangChain Usage

LangChain is used in two different roles:

- RAG adapters provide `Document`, `Embeddings`, and persistent Chroma vector stores.
- [`specialists.py`](../backend/engine/specialists.py) provides three source agents backed by
  `create_agent` and `ChatOllama`. Each agent has exactly one read-only `@tool`:
  `retrieve_transcript_evidence` or `retrieve_project_evidence`.

The application retrieves the source evidence before creating the agent, then binds that evidence
to a tool closure. The tool cannot select a group, source, URL, credential, or CRUD operation.
`TrustedQueryContext` is supplied by authenticated application code and restricts each specialist
to its allowed source and group.

The email-agent keeps its finite command schema, deterministic validation, and explicit
`DiarisationClient` calls. Model output cannot directly select backend operations. CRUD and
transcript-submission actions remain explicit application workflows.

## LangGraph Workflows

### Main backend

[`query_graph.py`](../backend/engine/query_graph.py) is the unified group-query parent workflow:

```mermaid
flowchart LR
    S[START] --> R[route: explicit sources or inferred source selection]
    R --> Q[retrieve: authorized transcript, GitHub, or Trello specialist]
    Q --> C[compose: deterministic source sections, evidence IDs, facts, and failures]
    C --> E[END]
```

The `route` node uses requested sources when supplied and otherwise asks Ollama to select from the
sources available to the group. It also loads the latest matching conversation turn for an optional
conversation ID.

The `retrieve` node binds a trusted context for each source and invokes one specialist. Specialist
retrieval uses existing complete-window or filtered-semantic paths, deterministic statistics, and
stable evidence IDs. Partial failures are retained in the response; a second model pass does not
rewrite or recalculate quantitative facts.

The `compose` node adds source labels and evidence IDs, preserves partial-source errors, and stores
the turn for follow-up state when a conversation ID is present. Prior answers are disambiguation
context only: specialists re-query current evidence.

The source-specific API endpoints call the matching specialist directly unless
`retrieve_only=true` is used for conversation retrieval. The unified endpoint calls
`run_unified_query`; see [`queries.py`](../backend/routes/queries.py).

[`report_graph.py`](../backend/engine/report_graph.py) has two nodes: `collect` and `synthesise`.
`collect` reads meeting summaries/comments from Postgres, uses transcript chunks for meetings
without summaries, and asks the project RAG service for GitHub/Trello evidence. `synthesise` sends
that evidence to Ollama and returns a cited report. The graph is called by the report API and job
handlers.

### Email-agent

These workflows call the `DiarisationClient` directly:

| Graph | Flow | Current entry point / note |
| --- | --- | --- |
| [`submit_transcript_graph.py`](../services/email-agent/app/llm/submit_transcript_graph.py) | Validate file -> resolve date -> login -> list groups -> resolve group -> create meeting -> upload VTT -> resolve/add attendees | Invoked by the submit-transcript handler. The graph does not itself send the completion email; the handler persists job state and queues the reply. |
| [`log_meeting_graph.py`](../services/email-agent/app/llm/log_meeting_graph.py) | Login -> list groups -> resolve group -> create meeting -> save notes | Invoked by the log-meeting handler. Uses direct client calls. |
| [`comment_graph.py`](../services/email-agent/app/llm/comment_graph.py) | Login -> add comment | Exposed through `CommandGraphDispatcher`; direct client calls, not the tool wrappers. |

The graph files are the source of truth for their nodes and transitions; surrounding handlers own
job persistence and email delivery.

Email data queries use a separate, validated path. [`assess_query.py`](../services/email-agent/app/handlers/assess_query.py)
authenticates the sender, deterministically matches an authorized group, creates source-specific
questions, and calls the backend unified endpoint once. The backend parent owns specialist selection
and evidence composition. Email follow-ups can reuse bounded prior context, but the backend re-queries
the current sources and persists a new turn.

## Storage And Retrieval

There are two RAG paths with different data and retrieval rules. Both return evidence to their
callers. The specialist tools expose read-only evidence returned by these application services;
model output cannot change the retrieval scope.

### Meeting transcripts

1. Upload or transcription reaches [`indexer.py`](../backend/transcript_rag/indexer.py), which sends
   the VTT through `vtt_rag`: verification, cue parsing, speaker-turn grouping, and chunking.
   The live provided-VTT path is `routes/upload.py` -> `transcript_processing` job ->
   `backend/jobs/handlers.py`; the server-generated-VTT path calls `index_transcript` from
   `backend/processing/transcribe.py`. Both call the same indexer.
2. Chunks retain provenance such as meeting ID/title/date, speaker, time range, and chunk ID.
   `LocalEmbeddings` in [`embeddings.py`](../backend/transcript_rag/embeddings.py) adapts the
   configured local SentenceTransformer model to LangChain's `Embeddings` interface.
3. [`vectorstore.py`](../backend/transcript_rag/vectorstore.py) wraps persistent Chroma in
   LangChain's `Chroma`. Collections are named per group. Chunk IDs are upserted, obsolete chunks
   for a re-indexed meeting are removed, and `group_id` plus transcript metadata are stored with
   each document.
4. `search_transcripts` in `indexer.py` calls `search_chunks`; Chroma performs similarity search
   and applies optional meeting/date filters. Lower Chroma distance means a closer match.
5. `process_vtt_file` writes a separate `stats.json` with deterministic per-speaker duration,
   word, turn, and meeting-share metrics. For a conversation query,
   [`group_service.py`](../backend/project_rag/group_service.py) scopes transcript-bearing meetings
   by authorized group, optional meeting ID, and the half-open date range `[since, until)`, then
   loads those artifacts. The API returns them as `transcript_stats`, including completeness and
   any missing meeting IDs; the prompt tells Ollama to use them for numeric claims and use Chroma
   extracts for qualitative claims.
6. A bounded date-window request first tries to fetch every matching chunk in chronological order.
   If the window exceeds the configured limit, it falls back to semantic search. `retrieve_only=true`
   returns chunks and stats without an Ollama answer; otherwise extracts are bounded by the prompt
   context limit and sent with explicit citation instructions.

The live application uses `process_vtt_file` through `index_transcript`.

### GitHub and Trello project data

1. [`ingest_service.py`](../backend/project_rag/services/ingest_service.py) fetches source activity
   and stores structured rows in Postgres. Commit, issue, comment, review-comment, and Trello
   action chunkers produce retrieval text plus metadata.
2. [`chunking/types.py`](../backend/project_rag/chunking/types.py) turns each chunk into a
   LangChain `Document`. `vectorstore.py` stores its text, metadata, and embedding in Chroma,
   batched for upserts. Postgres keeps the structured record; its `chroma_id` references the
   corresponding vector chunk.
3. Collections are namespaced by group/repository and content type: `commits`, `discussions`,
   and `trello`. The query layer scopes vector search by `repo_name`, applies the requested
   `[since, until)` timestamp filters, combines results from relevant collections, and returns a
   relevance-selected sample ordered newest-first.
4. For a date-bounded query, [`query_service.py`](../backend/project_rag/services/query_service.py)
   first reads every matching row from Postgres when within the configured row limit and rebuilds
   equivalent chunks; otherwise it falls back to filtered Chroma sampling. Project SQL facts use
   the same half-open date interval, so structured totals and retrieved evidence share a scope.
5. The service formats bounded extracts, asks Ollama to answer using the facts and evidence, then
   returns the answer, source metadata, Chroma distances, completeness/truncation information,
   and statistics through [`group_service.py`](../backend/project_rag/group_service.py).

```mermaid
flowchart LR
    V[VTT] --> VP[verify, parse, chunk]
    VP --> TE[local embeddings]
    TE --> TC[(Chroma transcript collection)]
    TQ[transcript question] --> TS[filtered semantic search or complete window]
    TC --> TS
    TS --> TA[Ollama answer + transcript evidence]

    G[GitHub/Trello APIs] --> GI[ingest, persist rows in Postgres]
    GI --> PC[chunk + embed]
    PC --> CC[(Chroma project collections)]
    GI --> SQL[complete-window retrieval + project statistics]
    PQ[project question] --> PR[SQL complete window or filtered Chroma search]
    CC --> PR
    SQL --> PR
    PR --> PA[Ollama answer + project evidence]
```

## Suggested Reading Order

1. Read [`query_graph.py`](../backend/engine/query_graph.py) to see LangGraph routing versus
   source retrieval and follow-up state.
2. Read [`specialists.py`](../backend/engine/specialists.py) to see the read-only LangChain tools,
   trusted source context, deterministic facts, and stable evidence adapters.
3. Follow the transcript path through [`indexer.py`](../backend/transcript_rag/indexer.py),
   [`vectorstore.py`](../backend/transcript_rag/vectorstore.py), and
   [`group_service.py`](../backend/project_rag/group_service.py). Try the conversation query's
   `retrieve_only` option to inspect returned chunks before model generation.
4. Follow project indexing through [`ingest_service.py`](../backend/project_rag/services/ingest_service.py),
   [`chunking/types.py`](../backend/project_rag/chunking/types.py),
   [`vectorstore.py`](../backend/project_rag/vectorstore.py), and
   [`query_service.py`](../backend/project_rag/services/query_service.py).
5. Compare the explicit direct-client email-agent graphs above with the backend query/report
   graphs. For implementation status and remaining work, see the
   [NLP agent roadmap](roadmap.md).

Useful tests include `backend/tests/test_transcript_windows.py` for transcript retrieval behavior,
`backend/tests/test_query_agent_specialists.py` for specialist scope and tools,
`backend/tests/test_queries_api.py` for parent routing and API behavior, and the report tests for
report synthesis.