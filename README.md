# Curriculum Equivalence

Check which requirements a normalized transcript could satisfy after moving to a different curriculum version. This offline Perl CLI applies explicit course equivalence rules, checks credits and completion, and reports shared-course conflicts without counting the same course twice.

## Try the demo

Requires Perl 5.32+ with core modules; no install or network access.

```sh
perl curriculum-equivalence.pl --input demo/transfer.json --target BSIT-2026
prove -v tests/
```

The synthetic transfer meets three of five requirements. The legacy database course is eligible for both Applied SQL and the Data Elective, but can only fill one. A newer database course fills Database Core. Network Lab is unmet: one attempt used an incompatible catalog version, another had too few credits, and a third was not passed. The same transcript meets the single requirement in the intentionally abbreviated `BSIT-2024` fixture.

## Model your plans

Use generated JSON with unique object keys. Each plan names an institutional curriculum version. Each requirement declares the minimum credits and exactly which course codes and catalog versions it accepts. Include direct equivalents explicitly; a matching code alone is never sufficient.

```json
{
  "plans": [{
    "version": "BSIT-2026",
    "requirements": [{
      "id": "DatabaseCore",
      "minimum_credits": 5,
      "accepts": [{"course": "DB201", "version": "catalog-2024"}]
    }]
  }],
  "attempts": [{
    "id": "a1", "course": "DB201", "version": "catalog-2024",
    "credits": 5, "result": "passed"
  }]
}
```

Use integer credit units (1–240). If credits have fractions, scale all amounts to a common smaller integer unit consistently. Supply at most one normalized attempt per course code, even across catalog versions. Resolve repeated attempts using your institution's rule before creating the input. Use opaque identifiers; no names or contact details are needed.

## Read the report

The planner finds a maximum matching between requirements and eligible courses, using each course once. It maximizes the number of met requirements, not credits, grades, or institutional priority. When several equally good assignments exist, the tool returns one deterministic assignment; alphabetical identifiers break ties when exploring equally constrained requirements.

- `met`: Includes the assigned attempt and all eligible alternatives.
- `shared_course_conflict`: Has eligible attempts, but each was used by another requirement in the reported assignment. The report identifies those requirements.
- `no_eligible_course`: No attempt matched the accepted versions, completion status, and minimum credits. Attempts with a listed course code show their first rejection reason (version, pass, then credit check).

Exit 0 means all listed requirements were met. Exit 1 means one or more are unmet and still produces a JSON report. Exit 2 means invalid input and writes a diagnostic to stderr. This is a planning aid, not a transfer approval. The model does not represent course bundles, credit splitting, many-to-one equivalences, residency/grade rules, or dependencies; route those cases through the institution.
