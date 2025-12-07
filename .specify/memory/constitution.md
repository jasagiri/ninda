<!--
SYNC IMPACT REPORT
==================
Version change: 0.0.0 → 0.0.1 (initial draft, pre-release)
Modified principles: N/A (initial version)
Added sections:
  - Core Principles (7 principles)
  - Security Requirements
  - Quality Gates
  - Governance
Removed sections: N/A (initial version)
Templates requiring updates:
  - .specify/templates/plan-template.md: ✅ compatible (has Constitution Check section)
  - .specify/templates/spec-template.md: ✅ compatible (requirements-driven)
  - .specify/templates/tasks-template.md: ✅ compatible (supports TDD workflow)
  - .specify/templates/checklist-template.md: ✅ compatible (generic structure)
  - .specify/templates/agent-file-template.md: ✅ compatible (generic structure)
Follow-up TODOs:
  - RATIFICATION_DATE: Set upon v0.1.0 release
-->

# Ninda Constitution

## Core Principles

### I. Test-First (NON-NEGOTIABLE)

Test-Driven Development is mandatory for all feature implementation.

- Tests MUST be written before implementation code
- Tests MUST fail before implementation begins (Red phase)
- Implementation MUST make tests pass with minimal code (Green phase)
- Code MUST be refactored only after tests pass (Refactor phase)
- User stories MUST have acceptance tests defined in specification
- No production code changes without corresponding test coverage

**Rationale**: Test-first ensures requirements are understood before coding, prevents
over-engineering, and guarantees testable designs from the start.

### II. Library-First

Every feature starts as a standalone library.

- Libraries MUST be self-contained with clear boundaries
- Libraries MUST be independently testable without external dependencies
- Libraries MUST have documented public APIs
- Libraries MUST have a clear, singular purpose
- No organizational-only libraries (libraries that exist solely to group code)
- Dependencies between libraries MUST be explicit and minimal

**Rationale**: Library-first architecture enables reuse, simplifies testing, enforces
separation of concerns, and makes the system easier to understand and maintain.

### III. CLI Interface

Every library exposes functionality via command-line interface.

- CLI MUST accept input via stdin and/or command-line arguments
- Output MUST go to stdout; errors MUST go to stderr
- CLI MUST support both JSON and human-readable output formats
- Exit codes MUST follow conventions (0 = success, non-zero = error)
- Help text MUST be available via --help flag
- Version information MUST be available via --version flag

**Rationale**: CLI exposure enables composition, scripting, automation, and debugging.
Text-based interfaces are universally accessible and testable.

### IV. Integration Testing

Integration tests are required at library boundaries.

- Contract tests MUST exist for all public library interfaces
- Tests MUST verify inter-service communication when applicable
- Shared schemas MUST have validation tests
- Breaking changes MUST be detected by integration tests before merge
- Integration tests MUST run in CI/CD pipeline

**Rationale**: Integration testing catches boundary issues that unit tests miss and
ensures components work together as expected.

### V. Observability

All components must support debugging and monitoring.

- Text I/O ensures debuggability at every level
- Structured logging MUST be implemented for all operations
- Log levels MUST follow conventions (DEBUG, INFO, WARN, ERROR)
- Errors MUST include context sufficient for diagnosis
- Performance-critical paths SHOULD emit timing information

**Rationale**: Observability enables rapid debugging, performance analysis, and
operational monitoring in production.

### VI. Versioning & Breaking Changes

Version changes follow semantic versioning with migration support.

- Version format: MAJOR.MINOR.PATCH
- MAJOR: Backward-incompatible API changes
- MINOR: New functionality, backward compatible
- PATCH: Bug fixes, backward compatible
- Breaking changes MUST include migration documentation
- Deprecation warnings MUST precede removal by at least one minor version
- CHANGELOG MUST be maintained for all version changes

**Rationale**: Predictable versioning enables safe upgrades and clear communication
about change impact.

### VII. Simplicity (YAGNI)

Start simple; complexity must be justified.

- Implement only what is needed for current requirements
- No speculative features or "future-proofing" abstractions
- Duplicate code is acceptable if abstraction adds complexity
- Three similar lines are better than one premature abstraction
- Refactoring happens when duplication becomes problematic, not before
- Every abstraction MUST have a concrete, current use case

**Rationale**: Premature abstraction increases cognitive load, maintenance burden,
and often solves the wrong problem. Simplicity enables agility.

## Security Requirements

Security is a first-class concern in all development.

- Input validation MUST occur at system boundaries (user input, external APIs)
- Secrets MUST NOT be committed to version control
- Authentication and authorization MUST be explicit, never implicit
- Dependencies MUST be audited for known vulnerabilities
- Security-sensitive operations MUST be logged
- Principle of least privilege MUST guide access control design

**Compliance**: All code MUST pass security linting before merge.

## Quality Gates

All code must pass quality gates before merge.

### Code Review Requirements

- All changes require at least one reviewer approval
- Self-merging is prohibited for non-trivial changes
- Reviewers MUST verify constitution compliance

### Testing Gates

- All tests MUST pass in CI before merge
- Code coverage MUST NOT decrease (baseline enforced)
- New code MUST have tests unless explicitly exempted with justification

### Deployment Approval

- Main branch is protected; direct commits prohibited
- Release branches require explicit approval
- Rollback procedures MUST be documented and tested

## Governance

This constitution supersedes all other development practices within the project.

### Amendment Procedure

1. Propose amendment via pull request to constitution file
2. Document rationale and impact assessment
3. Obtain approval from project maintainers
4. Update version according to semantic versioning
5. Propagate changes to dependent templates and documentation

### Versioning Policy

- MAJOR: Principle removal, redefinition, or backward-incompatible governance change
- MINOR: New principle or section added, material expansion of guidance
- PATCH: Clarifications, wording improvements, typo fixes

### Compliance Review

- All pull requests MUST verify constitution compliance
- Complexity beyond constitution guidelines MUST be justified in PR description
- Use `.specify/templates/` for runtime development guidance

**Version**: 0.0.1 | **Ratified**: TODO(RATIFICATION_DATE): Set upon v0.1.0 release | **Last Amended**: 2025-12-07
