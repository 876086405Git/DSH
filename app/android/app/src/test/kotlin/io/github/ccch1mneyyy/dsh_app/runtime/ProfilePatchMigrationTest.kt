package io.github.ccch1mneyyy.dsh_app.runtime

import org.junit.Assert.*
import org.junit.Test
import java.io.File
import java.nio.file.Files

class ProfilePatchMigrationTest {
    @Test fun stripsAgentLoopAgentsWhilePreservingMaxParallelToolCallsAndJsTags() {
        val before = """
            # user comments stay intact
            - id: sandbox-policy
              config:
                mode: !!js process.env.DSH_PERMISSION_MODE ?? 'workspace-write'
            - id: agent-loop
              name: "@deepseek-ai/dsh-agent-loop"
              config:
                agents: []
                maxParallelToolCalls: 20
        """.trimIndent() + "\n"

        val result = ProfilePatchMigration.migrateText(before)
        assertTrue(result.changed)
        assertEquals(listOf("agent-loop.agents"), result.removed)
        assertEquals(
            """
            # user comments stay intact
            - id: sandbox-policy
              config:
                mode: !!js process.env.DSH_PERMISSION_MODE ?? 'workspace-write'
            - id: agent-loop
              name: "@deepseek-ai/dsh-agent-loop"
              config:
                maxParallelToolCalls: 20
            """.trimIndent() + "\n",
            result.text,
        )
        // Idempotent on second run.
        val second = ProfilePatchMigration.migrateText(result.text)
        assertFalse(second.changed)
        assertEquals(result.text, second.text)
    }

    @Test fun stripsMultilineAgentsBlockAndPreservesSiblingComment() {
        val before = """
            - id: agent-loop
              name: '@deepseek-ai/dsh-agent-loop'
              config:
                agents:
                  - id: main
                    model: deepseek-chat
                # keep this comment
                maxParallelToolCalls: 8
        """.trimIndent() + "\n"

        val result = ProfilePatchMigration.migrateText(before)
        assertEquals(listOf("agent-loop.agents"), result.removed)
        assertEquals(
            """
            - id: agent-loop
              name: '@deepseek-ai/dsh-agent-loop'
              config:
                # keep this comment
                maxParallelToolCalls: 8
            """.trimIndent() + "\n",
            result.text,
        )
    }

    @Test fun stripsIndentlessAgentsSequenceAlignedWithKey() {
        val before = """
            - id: agent-loop
              name: '@deepseek-ai/dsh-agent-loop'
              config:
                agents:
                - id: researcher
                  model: deepseek-chat
                - id: helper
                maxParallelToolCalls: 20
        """.trimIndent() + "\n"

        val result = ProfilePatchMigration.migrateText(before)
        assertEquals(listOf("agent-loop.agents"), result.removed)
        assertEquals(
            """
            - id: agent-loop
              name: '@deepseek-ai/dsh-agent-loop'
              config:
                maxParallelToolCalls: 20
            """.trimIndent() + "\n",
            result.text,
        )
    }

    @Test fun removesEmptiedConfigKeySoConfigDoesNotBecomeNull() {
        val before = """
            - id: agent-loop
              name: '@deepseek-ai/dsh-agent-loop'
              config:
                agents: []
        """.trimIndent() + "\n"

        val result = ProfilePatchMigration.migrateText(before)
        assertEquals(listOf("agent-loop.agents"), result.removed)
        assertEquals(
            """
            - id: agent-loop
              name: '@deepseek-ai/dsh-agent-loop'
            """.trimIndent() + "\n",
            result.text,
        )
    }

    @Test fun stripsToolsAndSessionControllerDeprecatedKeys() {
        val before = """
            - id: tools
              config:
                mode: native
                maxParallelSubCalls: 4
            - id: api-session-controller
              config:
                nativeOpen: true
                keepOther: 1
        """.trimIndent() + "\n"

        val result = ProfilePatchMigration.migrateText(before)
        assertEquals(
            listOf("tools.mode", "tools.maxParallelSubCalls", "api-session-controller.nativeOpen"),
            result.removed,
        )
        assertEquals(
            """
            - id: tools
            - id: api-session-controller
              config:
                keepOther: 1
            """.trimIndent() + "\n",
            result.text,
        )
    }

    @Test fun ignoresBlockScalarLookalikesAndInsertRows() {
        val before = """
            - id: plan-mode
              config:
                section: |
                  - id: agent-loop
                    config:
                      agents: []
            - insert:
                - id: agent-loop
                  config:
                    agents: []
        """.trimIndent() + "\n"

        val result = ProfilePatchMigration.migrateText(before)
        assertFalse(result.changed)
        assertEquals(before, result.text)
    }

    @Test fun handlesInlineFlowConfigAndJsonPatchFormat() {
        val flow = "- id: agent-loop\n  config: { agents: [], maxParallelToolCalls: 16 }\n"
        val flowResult = ProfilePatchMigration.migrateText(flow)
        assertEquals(listOf("agent-loop.agents"), flowResult.removed)
        assertEquals("- id: agent-loop\n  config: { maxParallelToolCalls: 16 }\n", flowResult.text)

        val flowOnly = "- id: agent-loop\n  config: { agents: [] }\n"
        val flowOnlyResult = ProfilePatchMigration.migrateText(flowOnly)
        assertEquals("- id: agent-loop\n", flowOnlyResult.text)

        val json = """[{"id":"agent-loop","name":"@deepseek-ai/dsh-agent-loop","config":{"agents":[],"maxParallelToolCalls":12}}]""" + "\n"
        val jsonResult = ProfilePatchMigration.migrateText(json)
        assertEquals(listOf("agent-loop.agents"), jsonResult.removed)
        assertFalse(jsonResult.text.contains("\"agents\""))
        assertTrue(jsonResult.text.contains("\"maxParallelToolCalls\": 12"))
        assertTrue(jsonResult.text.contains("@deepseek-ai/dsh-agent-loop"))
    }

    @Test fun migratesBothProfilePatchAndHomePatchInRootfs() {
        val rootfs = Files.createTempDirectory("patch-migration-").toFile()
        try {
            val webPatch = File(rootfs, "root/.dsh/profiles/web/cordis.patch.yml")
            val homePatch = File(rootfs, "root/.dsh/cordis.patch.yml")
            webPatch.parentFile.mkdirs()
            webPatch.writeText("- id: agent-loop\n  config:\n    agents: []\n    maxParallelToolCalls: 15\n")
            homePatch.writeText("- id: tools\n  config:\n    mode: ptc\n")

            val removed = ProfilePatchMigration.migrate(rootfs)
            assertEquals(listOf("agent-loop.agents", "tools.mode"), removed)
            assertEquals("- id: agent-loop\n  config:\n    maxParallelToolCalls: 15\n", webPatch.readText())
            assertEquals("- id: tools\n", homePatch.readText())
            assertTrue(ProfilePatchMigration.migrate(rootfs).isEmpty())
        } finally {
            rootfs.deleteRecursively()
        }
    }

    @Test fun disablesThirdPartyBundlesWithoutRemovingShippedCoreOrDependencies() {
        val rootfs = Files.createTempDirectory("disable-third-party-").toFile()
        try {
            val pkg = File(rootfs, "root/.dsh/profiles/web/package.json")
            pkg.parentFile.mkdirs()
            pkg.writeText(
                """
                {
                  "name": "dsh-profile-web",
                  "dependencies": {
                    "dshmarket": "1.80.0",
                    "@deepseek-ai/dsh-subagent-codex": "0.2.2-rc.1"
                  },
                  "dsh": {
                    "profile": {
                      "bundles": [
                        "@deepseek-ai/dsh-base",
                        "@deepseek-ai/dsh-web-app",
                        "@deepseek-ai/dsh-client-ui-exec-host",
                        "dshmarket",
                        "@deepseek-ai/dsh-subagent-codex",
                        "local-custom-plugin"
                      ]
                    }
                  }
                }
                """.trimIndent() + "\n",
            )

            assertEquals(
                listOf("dshmarket", "@deepseek-ai/dsh-subagent-codex", "local-custom-plugin"),
                LastKnownGood.readThirdPartyBundles(rootfs),
            )
            val disabled = LastKnownGood.disableThirdPartyBundles(rootfs, pid = { 12345 })
            assertEquals(listOf("dshmarket", "@deepseek-ai/dsh-subagent-codex", "local-custom-plugin"), disabled)
            assertTrue(LastKnownGood.readThirdPartyBundles(rootfs).isEmpty())
            val after = pkg.readText()
            assertTrue(after.contains("\"@deepseek-ai/dsh-base\""))
            assertTrue(after.contains("\"@deepseek-ai/dsh-web-app\""))
            assertTrue(after.contains("\"@deepseek-ai/dsh-client-ui-exec-host\""))
            // Dependencies remain installed so the user can re-enable without network.
            assertTrue(after.contains("\"dshmarket\": \"1.80.0\""))
            assertTrue(LastKnownGood.disableThirdPartyBundles(rootfs, pid = { 12345 }).isEmpty())
        } finally {
            rootfs.deleteRecursively()
        }
    }
}
