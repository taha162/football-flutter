import { roundRobin, singleElimination, assignGroups, groupStage, knockoutFromGroups, computeStandings, bracketSeedOrder, roundName } from "./tournament.ts";
const ids = (n: number) => Array.from({ length: n }, (_, i) => `t${String(i + 1).padStart(2, "0")}`);
const out: Record<string, unknown> = {};
for (const n of [2, 3, 4, 5, 6, 7, 8]) out[`rr${n}`] = roundRobin(ids(n), "A");
for (const n of [2, 3, 5, 6, 8, 11, 16]) out[`se${n}`] = singleElimination(ids(n));
for (const [n, g] of [[4, 2], [8, 2], [9, 3], [12, 4], [10, 3]] as const) {
  out[`ag${n}_${g}`] = assignGroups(ids(n), g);
  out[`gs${n}_${g}`] = groupStage(assignGroups(ids(n), g));
}
out.seed16 = bracketSeedOrder(16);
const t = ids(4);
const matches = [
  { home_team_id: "t01", away_team_id: "t02", home_score: 2, away_score: 1, status: "completed", result_status: "confirmed" },
  { home_team_id: "t03", away_team_id: "t04", home_score: 1, away_score: 1, status: "completed", result_status: "confirmed" },
  { home_team_id: "t01", away_team_id: "t03", home_score: 0, away_score: 1, status: "completed", result_status: "confirmed" },
  { home_team_id: "t02", away_team_id: "t04", home_score: 3, away_score: 0, status: "completed", result_status: "confirmed" },
  { home_team_id: "t04", away_team_id: "t01", home_score: 2, away_score: 2, status: "completed", result_status: "submitted" },
  { home_team_id: "t02", away_team_id: "t03", home_score: 1, away_score: 0, status: "completed" },
] as const;
out.standings = computeStandings(t, matches as never, { win: 3, draw: 1, loss: 0 }, ["t04", "t03", "t02", "t01"]);
out.ko = knockoutFromGroups({ A: computeStandings(t, matches as never), B: computeStandings(["t05", "t06", "t07"], []) }, 2);
out.rounds = [1, 2, 3, 4].map((r) => roundName(r, 4));
console.log(JSON.stringify(out));
