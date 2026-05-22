from __future__ import annotations

import csv
import io
import json
import math
import re
from collections import Counter
from datetime import date
from pathlib import Path
from typing import Any

import httpx
from fastapi import FastAPI, File, Form, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel


APP_DIR = Path(__file__).parent
DATA_PATH = APP_DIR / "realistic_restaurant_reviews.csv"
MEMORY_PATH = APP_DIR / "memory_store.json"
OLLAMA_URL = "http://localhost:11434/api/generate"
OLLAMA_MODEL = "llama3.2"
TOKEN_RE = re.compile(r"[a-z0-9']+")
STOP_WORDS = {
    "a",
    "about",
    "and",
    "are",
    "as",
    "at",
    "be",
    "but",
    "do",
    "does",
    "for",
    "from",
    "have",
    "how",
    "i",
    "in",
    "is",
    "it",
    "of",
    "on",
    "or",
    "our",
    "that",
    "the",
    "their",
    "this",
    "to",
    "was",
    "what",
    "when",
    "with",
    "you",
}
NEGATIVE_INTENT = {
    "bad",
    "complain",
    "complained",
    "complaint",
    "complaints",
    "critical",
    "disappointed",
    "issue",
    "issues",
    "negative",
    "problem",
    "problems",
    "wrong",
    "worst",
}
POSITIVE_INTENT = {
    "best",
    "favorite",
    "good",
    "great",
    "like",
    "liked",
    "love",
    "loved",
    "positive",
    "recommend",
}


class AskRequest(BaseModel):
    question: str


class AddTextRequest(BaseModel):
    title: str = "Pasted note"
    text: str
    source: str = "pasted-text"
    rating: int | None = None


class AddDataResponse(BaseModel):
    added: int
    total_documents: int


class Evidence(BaseModel):
    title: str
    date: str
    rating: int
    review: str
    score: float
    source: str = "default-reviews"


class Stage(BaseModel):
    label: str
    detail: str
    active_nodes: list[int]


class AskResponse(BaseModel):
    answer: str
    stages: list[Stage]
    evidence: list[Evidence]
    model: str
    used_ollama: bool
    total_documents: int


def tokenize(text: str) -> list[str]:
    return [token for token in TOKEN_RE.findall(text.lower()) if token not in STOP_WORDS]


def normalize_document(
    title: str,
    content: str,
    *,
    rating: int | None = None,
    doc_date: str | None = None,
    source: str = "default-reviews",
) -> dict[str, Any]:
    return {
        "Title": title.strip() or "Untitled memory",
        "Review": content.strip(),
        "Rating": max(1, min(5, int(rating or 3))),
        "Date": doc_date or date.today().isoformat(),
        "Source": source,
    }


def prepare_documents(rows: list[dict[str, Any]]) -> list[dict[str, Any]]:
    prepared = []
    for row in rows:
        text = f"{row['Title']} {row['Review']}"
        row["Rating"] = int(row.get("Rating") or 3)
        row["Source"] = row.get("Source") or "default-reviews"
        row["_tokens"] = tokenize(text)
        row["_counts"] = Counter(row["_tokens"])
        prepared.append(row)
    return prepared


def load_default_reviews() -> list[dict[str, Any]]:
    with DATA_PATH.open(newline="", encoding="utf-8") as handle:
        rows = list(csv.DictReader(handle))

    return [
        normalize_document(
            row.get("Title", "Restaurant review"),
            row.get("Review", ""),
            rating=int(row.get("Rating") or 3),
            doc_date=row.get("Date"),
            source="default-reviews",
        )
        for row in rows
        if row.get("Review")
    ]


def load_user_memory() -> list[dict[str, Any]]:
    if not MEMORY_PATH.exists():
        return []
    try:
        with MEMORY_PATH.open(encoding="utf-8") as handle:
            data = json.load(handle)
    except json.JSONDecodeError:
        return []
    return [
        normalize_document(
            item.get("Title", "Imported memory"),
            item.get("Review", ""),
            rating=item.get("Rating"),
            doc_date=item.get("Date"),
            source=item.get("Source", "user-memory"),
        )
        for item in data
        if item.get("Review")
    ]


def save_user_memory(rows: list[dict[str, Any]]) -> None:
    clean_rows = [
        {
            "Title": row["Title"],
            "Review": row["Review"],
            "Rating": row["Rating"],
            "Date": row["Date"],
            "Source": row["Source"],
        }
        for row in rows
    ]
    with MEMORY_PATH.open("w", encoding="utf-8") as handle:
        json.dump(clean_rows, handle, indent=2)


def rebuild_index() -> None:
    global REVIEWS, DOC_FREQ, DOC_COUNT
    REVIEWS = prepare_documents(load_default_reviews() + load_user_memory())
    DOC_FREQ = Counter(token for row in REVIEWS for token in set(row["_tokens"]))
    DOC_COUNT = len(REVIEWS)


REVIEWS: list[dict[str, Any]] = []
DOC_FREQ: Counter[str] = Counter()
DOC_COUNT = 0
rebuild_index()


def retrieve(question: str, limit: int = 5) -> list[Evidence]:
    query_tokens = tokenize(question)
    query_counts = Counter(query_tokens)
    wants_negative = bool(set(query_tokens) & NEGATIVE_INTENT)
    wants_positive = bool(set(query_tokens) & POSITIVE_INTENT)
    scored: list[tuple[float, dict[str, Any]]] = []

    for row in REVIEWS:
        score = 0.0
        doc_counts = row["_counts"]
        doc_length = max(len(row["_tokens"]), 1)

        for token, query_count in query_counts.items():
            if token in doc_counts:
                idf = math.log((DOC_COUNT + 1) / (DOC_FREQ[token] + 1)) + 1
                score += query_count * (doc_counts[token] / doc_length) * idf

        if str(row["Rating"]) in question:
            score += 0.04
        if wants_negative:
            score += (5 - row["Rating"]) * 0.025
        if wants_positive:
            score += row["Rating"] * 0.018

        scored.append((score, row))

    best_rows = sorted(scored, key=lambda item: item[0], reverse=True)[:limit]
    if all(score == 0 for score, _ in best_rows):
        best_rows = [(0.01, row) for row in REVIEWS[:limit]]

    return [
        Evidence(
            title=row["Title"],
            date=row["Date"],
            rating=row["Rating"],
            review=row["Review"],
            score=round(score, 4),
            source=row["Source"],
        )
        for score, row in best_rows
    ]


def build_prompt(question: str, evidence: list[Evidence]) -> str:
    snippets = "\n".join(
        f"- {item.title} ({item.date}, {item.rating}/5): {item.review}"
        for item in evidence
    )
    return f"""
You are an AI guide explaining answers using retrieved memories.
Answer the user's question using only the evidence below. The evidence may be restaurant reviews, pasted notes, or imported files.
Keep the answer direct, then add one short sentence explaining how retrieval helped.

Question: {question}

Evidence:
{snippets}
""".strip()


async def generate_with_ollama(prompt: str) -> tuple[str, bool]:
    try:
        async with httpx.AsyncClient(timeout=45) as client:
            response = await client.post(
                OLLAMA_URL,
                json={"model": OLLAMA_MODEL, "prompt": prompt, "stream": False},
            )
        response.raise_for_status()
        data = response.json()
        return data.get("response", "").strip(), True
    except Exception:
        return "", False


def fallback_answer(question: str, evidence: list[Evidence]) -> str:
    if not evidence:
        return "I could not find matching review evidence yet."

    ratings = [item.rating for item in evidence]
    average = sum(ratings) / len(ratings)
    top = evidence[0]
    sentiment = "mostly positive" if average >= 4 else "mixed" if average >= 3 else "mostly critical"
    return (
        f"Based on the closest reviews, the answer looks {sentiment}. "
        f"The strongest match is '{top.title}', rated {top.rating}/5: {top.review} "
        f"The retriever surfaced {len(evidence)} related memories from the knowledge base and used them as context for this response."
    )


def stages_for(question: str, evidence: list[Evidence], used_ollama: bool) -> list[Stage]:
    return [
        Stage(
            label="Question enters the network",
            detail=f"The app turns '{question[:48]}' into searchable intent.",
            active_nodes=[0, 2, 4],
        ),
        Stage(
            label="Memory search",
            detail=f"The retriever compares the question with {DOC_COUNT} stored memories.",
            active_nodes=[1, 3, 5, 7],
        ),
        Stage(
            label="Relevant memories light up",
            detail=f"{len(evidence)} review fragments are selected as evidence.",
            active_nodes=[2, 6, 8, 10],
        ),
        Stage(
            label="Answer generation",
            detail="Ollama generated the final answer." if used_ollama else "Ollama was unavailable, so a local evidence summary was used.",
            active_nodes=[0, 5, 9, 11],
        ),
    ]


app = FastAPI(title="Neuron RAG Backend")
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.get("/health")
def health() -> dict[str, Any]:
    user_memory_count = len(load_user_memory())
    return {
        "ok": True,
        "documents": DOC_COUNT,
        "default_reviews": DOC_COUNT - user_memory_count,
        "user_memories": user_memory_count,
        "model": OLLAMA_MODEL,
    }


@app.post("/memory/text", response_model=AddDataResponse)
def add_text_memory(request: AddTextRequest) -> AddDataResponse:
    chunks = split_text_into_memories(request.text)
    existing = load_user_memory()
    new_rows = [
        normalize_document(
            request.title if len(chunks) == 1 else f"{request.title} #{index + 1}",
            chunk,
            rating=request.rating,
            source=request.source,
        )
        for index, chunk in enumerate(chunks)
    ]
    save_user_memory(existing + new_rows)
    rebuild_index()
    return AddDataResponse(added=len(new_rows), total_documents=DOC_COUNT)


@app.post("/memory/file", response_model=AddDataResponse)
async def add_file_memory(file: UploadFile = File(...)) -> AddDataResponse:
    raw = await file.read()
    text = raw.decode("utf-8-sig", errors="replace")
    filename = file.filename or "uploaded-file"
    suffix = Path(filename).suffix.lower()

    rows = parse_csv_memories(text, filename) if suffix == ".csv" else []
    if not rows:
        rows = [
            normalize_document(
                f"{filename} #{index + 1}",
                chunk,
                source=f"file:{filename}",
            )
            for index, chunk in enumerate(split_text_into_memories(text))
        ]

    existing = load_user_memory()
    save_user_memory(existing + rows)
    rebuild_index()
    return AddDataResponse(added=len(rows), total_documents=DOC_COUNT)


@app.post("/ask", response_model=AskResponse)
async def ask(request: AskRequest) -> AskResponse:
    question = request.question.strip()
    evidence = retrieve(question)
    prompt = build_prompt(question, evidence)
    answer, used_ollama = await generate_with_ollama(prompt)

    if not answer:
        answer = fallback_answer(question, evidence)

    return AskResponse(
        answer=answer,
        stages=stages_for(question, evidence, used_ollama),
        evidence=evidence,
        model=OLLAMA_MODEL,
        used_ollama=used_ollama,
        total_documents=DOC_COUNT,
    )


def parse_csv_memories(text: str, filename: str) -> list[dict[str, Any]]:
    try:
        reader = csv.DictReader(io.StringIO(text))
        rows = list(reader)
    except csv.Error:
        return []

    memories = []
    for index, row in enumerate(rows):
        normalized = {key.lower().strip(): value for key, value in row.items() if key}
        content = (
            normalized.get("review")
            or normalized.get("content")
            or normalized.get("text")
            or normalized.get("body")
            or " ".join(value for value in normalized.values() if value)
        )
        if not content.strip():
            continue
        title = normalized.get("title") or normalized.get("name") or f"{filename} row {index + 1}"
        rating_text = normalized.get("rating") or normalized.get("score") or ""
        rating = int(float(rating_text)) if rating_text.replace(".", "", 1).isdigit() else None
        memories.append(
            normalize_document(
                title,
                content,
                rating=rating,
                doc_date=normalized.get("date"),
                source=f"csv:{filename}",
            )
        )
    return memories


def split_text_into_memories(text: str, chunk_size: int = 900) -> list[str]:
    paragraphs = [part.strip() for part in re.split(r"\n\s*\n", text) if part.strip()]
    chunks: list[str] = []
    current = ""

    for paragraph in paragraphs or [text.strip()]:
        if not paragraph:
            continue
        if len(current) + len(paragraph) + 2 <= chunk_size:
            current = f"{current}\n\n{paragraph}".strip()
            continue
        if current:
            chunks.append(current)
        while len(paragraph) > chunk_size:
            chunks.append(paragraph[:chunk_size].strip())
            paragraph = paragraph[chunk_size:].strip()
        current = paragraph

    if current:
        chunks.append(current)
    return chunks or [text[:chunk_size].strip()]
