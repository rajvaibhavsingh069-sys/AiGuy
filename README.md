# AI Neuron RAG App

A minimalist Flutter app that explains how a retrieval-augmented AI assistant works while it answers. The app uses a transparent neuron-inspired interface, a Python FastAPI backend, and a local searchable memory system.

The original idea came from a simple local restaurant-review RAG project. This version turns it into a mobile-ready AI experience where users can ask questions, see the retrieval path, and add new knowledge from pasted text, `.txt`, `.md`, or `.csv` files.

## Features

- Flutter chat UI with subtle animated neural background
- FastAPI backend for asking questions and adding knowledge
- Local retrieval over restaurant reviews and user-added memories
- Add knowledge by pasting normal text
- Upload `.csv`, `.txt`, or `.md` files into memory
- Evidence panel showing which memories were retrieved
- Works with Ollama `llama3.2` when available
- Falls back to a local evidence summary when Ollama is not running

## Project Structure

```text
ai_neuron_rag_app/
  backend/
    app.py
    realistic_restaurant_reviews.csv
    requirements.txt

  mobile/
    lib/main.dart
    pubspec.yaml
```

`backend/memory_store.json` is created automatically when you add your own memories. It is ignored by git so private uploaded data is not committed.

## Run The Backend

```powershell
cd backend
python -m pip install -r requirements.txt
python -m uvicorn app:app --host 127.0.0.1 --port 8000
```

Check that it is running:

```text
http://127.0.0.1:8000/health
```

## Optional Ollama Setup

The app can use Ollama for generated answers:

```powershell
ollama pull llama3.2
```

If Ollama is not available, the backend still returns answers using the retrieved evidence.

## Run The Flutter App

```powershell
cd mobile
flutter pub get
flutter run
```

For web preview:

```powershell
flutter run -d web-server --web-hostname 127.0.0.1 --web-port 5173
```

Then open:

```text
http://127.0.0.1:5173
```

## Add More Knowledge

Use the app header buttons:

- note icon: paste notes, reviews, product info, or documentation
- upload icon: import `.csv`, `.txt`, or `.md`

CSV import understands columns like:

```csv
Title,Review,Rating,Date
Battery test,The battery lasts two days but charges slowly,4,2026-05-22
```

This is not model fine-tuning. It adds new searchable memory to the RAG system so the assistant can answer from your files immediately.

## API Endpoints

```text
GET  /health
POST /ask
POST /memory/text
POST /memory/file
```

Example ask request:

```json
{
  "question": "What do customers complain about most?"
}
```

## Tech Stack

- Flutter
- Dart
- Python
- FastAPI
- Ollama-compatible generation
- Local keyword retrieval with evidence ranking

## Notes

This is an early prototype. Good next upgrades would be Chroma/vector embeddings, user accounts, persistent cloud storage, better mobile file handling, and streaming responses.
