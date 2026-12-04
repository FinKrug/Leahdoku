--!strict
-- Server entry point: loads and saves each player's data with DataStoreService.
--
-- TODO (Phase 3, Saving):
--   * Use ProfileStore (community library) or DataStoreService:GetDataStore("Leahdoku")
--   * Saved per player: current board (seed, marks, pieces, time, hearts),
--     solves log (seed, size, time, solvedAt), level reached, settings
--   * Save on a timer, on PlayerRemoving and in game:BindToClose so nothing is lost
--   * Client sends moves through a RemoteEvent; the server validates and stores them

print("Leahdoku server started")
