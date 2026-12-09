import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";

import type { AbsPath } from "@/core/index.ts";
import { registryPath } from "@/core/index.ts";
import { SeedService } from "@/modules/installation/steps/seed/seed.repository.ts";
import { WorkspaceParser } from "@/modules/workspace/index.ts";
import { makeFsMemoryFake } from "@/testing/fakes/fsMemory.fake.ts";
import { makeAppContext } from "@/testing/fixtures/testGateways.fixture.ts";

// SAFETY: fixed test fixtures, never a real filesystem lookup — matches
// `testGateways.fixture.ts`'s `DEFAULT_HOME`.
const HOME = "/home/test" as AbsPath;
// SAFETY: same reasoning as `HOME` above.
const REPO_ROOT = "/repo" as AbsPath;

const SHIPPED_EXAMPLE = readFileSync(
  new URL("../../../../../registry.example.toml", import.meta.url),
  "utf-8",
);

describe("SeedService — seeding registry.toml from registry.example.toml", () => {
  test("seeds the registry when none exists yet", async () => {
    const fs = makeFsMemoryFake();
    fs.seedFile(
      SeedService.defaultExampleRegistryPath(REPO_ROOT),
      '[[workspace]]\nid = "example"\n',
    );
    const service = new SeedService(makeAppContext({ fs }));

    const outcome = await service.seed(REPO_ROOT, HOME);

    expect(outcome.seeded).toBe(true);
    expect(outcome.actionLine).toContain("seeded registry ->");
    const written = await fs.readFile(registryPath(HOME));
    expect(written).toBe('[[workspace]]\nid = "example"\n');
  });

  test("leaves an existing registry untouched", async () => {
    const fs = makeFsMemoryFake();
    fs.seedFile(
      SeedService.defaultExampleRegistryPath(REPO_ROOT),
      '[[workspace]]\nid = "example"\n',
    );
    fs.seedFile(registryPath(HOME), '[[workspace]]\nid = "real"\n');
    const service = new SeedService(makeAppContext({ fs }));

    const outcome = await service.seed(REPO_ROOT, HOME);

    expect(outcome.seeded).toBe(false);
    expect(outcome.actionLine).toBe("registry exists (left as-is)");
    const content = await fs.readFile(registryPath(HOME));
    expect(content).toBe('[[workspace]]\nid = "real"\n');
  });

  test("the registry seeded from the shipped example has no workspace, so the first `workspace add` cannot clash with it", async () => {
    const fs = makeFsMemoryFake();
    fs.seedFile(SeedService.defaultExampleRegistryPath(REPO_ROOT), SHIPPED_EXAMPLE);
    const service = new SeedService(makeAppContext({ fs }));

    const outcome = await service.seed(REPO_ROOT, HOME);

    expect(outcome.seeded).toBe(true);
    const parsed = new WorkspaceParser().parse(await fs.readFile(registryPath(HOME)));
    expect(parsed).toEqual({ ok: true, value: [] });
    expect(SHIPPED_EXAMPLE).toContain('# id = "acme"');
  });
});
