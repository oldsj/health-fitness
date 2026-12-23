// Stands in for apple/Probe/Watch/Handoff.swift in the iOS-style check, where the real call
// doesn't exist. The real file is checked on its own, against macOS.
import Foundation
import RunPlan

func openInWorkoutApp(_ spec: RunSpec, id: UUID) async throws {}
