# Godot Forest Game

A 3D exploration and puzzle-solving video game developed in **Godot Engine 4** using **GDScript**. The experience begins at a bus stop (`BusStop`) and leads the player along a mountain trail toward a mysterious forest (`BosqueMuerto`), where they must observe their surroundings, collect clues in a journal, and solve various puzzles to progress.

---

## Key Features

- **Exploration and Environmental Storytelling:** Transitions between interconnected scenes (`Main.tscn`, `BusStop.tscn`, `BosqueMuerto.tscn`), featuring an introductory sequence (`IntroBus.gd`) and a dedicated user interface (`HUDBus.gd`).
- **Journal and Game State System:** Tracks clues and player progress, managed centrally via `JournalManager.gd` and `GameState.gd`.
- **Environment Generation and Modeling:** Construction of mountain paths (`MountainPathMesh.gd`), procedural generation of vegetation and a "dead forest" (`dead_forest_generator.gd`), high-resolution (2K/4K) PBR textures, and positional ambient audio.

---

## Requirements and Repository Download (Git LFS)

This repository uses **Git LFS (Large File Storage)** to handle heavy 3D models in `.glb` format (such as trees, vegetation, and environmental assets) that exceed GitHub's standard file size limit.

If you clone the project without having **Git LFS** installed, Git will only download text-based pointer files instead of the actual 3D models, causing Godot to report errors when opening the scenes.

### 1. Install Git LFS (required only once on your machine)

- **Windows:** Included with *Git for Windows*. Activate it by running the following command in your terminal:
```bash
git lfs install
