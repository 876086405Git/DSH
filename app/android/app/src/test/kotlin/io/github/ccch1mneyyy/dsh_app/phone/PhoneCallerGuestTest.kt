package io.github.ccch1mneyyy.dsh_app.phone

import java.io.File
import java.nio.file.Files
import org.junit.Assert.*
import org.junit.Test

class PhoneCallerGuestTest {
    @Test fun canonicalCallerPatchSurvivesUpgradeAndOldPatchRollback() {
        val root = Files.createTempDirectory("phone-caller-canonical").toFile()
        try {
            val info = File(root, "etc/dsh-app/runtime.json")
            info.parentFile.mkdirs()
            for (patch in listOf(PhoneGuest.CALLER_PATCH, "dsh-mcp-client.diff", PhoneGuest.CALLER_PATCH)) {
                info.writeText(Json.write(mapOf("dshPatches" to listOf(patch))))
                PhoneGuest.writeFiles(root, "export const name = 'skills';")
                val overlay = PhoneGuest.guestFile(root, PhoneGuest.PATCH).readText()
                assertTrue(patch, overlay.contains("        dshGoPhoneCaller: true\n"))
                assertTrue(patch, overlay.contains("    - id: dsh-app-phone-skills\n"))
            }
            info.writeText("{\"dshPatches\":[]}")
            PhoneGuest.writeFiles(root, "export const name = 'skills';")
            val overlay = PhoneGuest.guestFile(root, PhoneGuest.PATCH).readText()
            assertFalse(overlay.contains("dshGoPhoneCaller"))
            assertFalse(overlay.contains("dsh-app-phone-skills"))
        } finally {
            root.deleteRecursively()
        }
    }

    @Test fun versionOrRegistryWithoutExactPatchDoesNotEnableCaller() {
        val root = Files.createTempDirectory("phone-caller-capability").toFile()
        try {
            val registry = File(root, "opt/dsh/node_modules/@deepseek-ai/dsh-tool-registry-native/package.json")
            registry.parentFile.mkdirs()
            registry.writeText("{\"version\":\"0.3.0-alpha.1\"}")
            val info = File(root, "etc/dsh-app/runtime.json")
            info.parentFile.mkdirs()
            for (text in listOf("{\"dshVersion\":\"0.3.0-alpha.1\"}",
                "{\"dshPatches\":[\"pkg/dsh-mcp-client.diff\"]}",
                "{\"dshPatches\":\"dsh-mcp-client.diff\"}", "{\"dshPatches\":[null,1]}")) {
                info.writeText(text)
                val overlay = PhoneGuest.patchYaml(root)
                assertFalse(text, overlay.contains("dshGoPhoneCaller"))
                assertFalse(text, overlay.contains("dsh-app-phone-skills"))
            }
        } finally {
            root.deleteRecursively()
        }
    }

    @Test fun diagnosticsPresetDeniesInheritedToolsAndOwnsCompletePersonaWithoutRuntimeContext() {
        val yaml = PhoneGuest.DIAGNOSTICS_PRESET_YAML
        assertTrue(yaml.startsWith("    - id: preset-dsh-go-diagnostics\n"))
        assertTrue(yaml.contains("        id: dsh-go-diagnostics\n"))
        assertTrue(yaml.contains("              complete: true\n"))
        assertTrue(yaml.contains("              includeRuntimeContext: false\n"))
        assertEquals(listOf("@deepseek-ai/dsh-agent-preset", "/opt/dsh-app/phone/diagnostics-policy.mjs",
            "@deepseek-ai/dsh-tool-executor-native", "@deepseek-ai/dsh-persona"),
            Regex("name: '([^']+)'").findAll(yaml).map { it.groupValues[1] }.toList())
        assertEquals(3, Regex("(?m)^          - id:").findAll(yaml).count())
        assertTrue(PhoneGuest.DIAGNOSTICS_POLICY_JS.contains("export const inject = ['tools'];"))
        assertTrue(PhoneGuest.DIAGNOSTICS_POLICY_JS.contains("ctx.tools.restrict({ allow: [] });"))
        for (forbidden in listOf("dsh-mcp-client", "permission", "command-plan", "skills", "AGENTS.md")) {
            assertFalse(forbidden, yaml.contains(forbidden))
        }
    }

    @Test fun onlyInstalledCallerPatchEnablesManagedStdioOptIn() {
        val root = Files.createTempDirectory("phone-caller-guest").toFile()
        try {
            val info = File(root, "etc/dsh-app/runtime.json")
            assertEquals(PhoneGuest.PATCH_YAML + PhoneGuest.DIAGNOSTICS_PRESET_YAML, PhoneGuest.patchYaml(root))
            info.parentFile.mkdirs()
            for (text in listOf("not json", "{}", "{\"dshPatches\":[\"unrelated.diff\"]}")) {
                info.writeText(text)
                assertEquals(PhoneGuest.PATCH_YAML + PhoneGuest.DIAGNOSTICS_PRESET_YAML, PhoneGuest.patchYaml(root))
            }
            info.writeText(Json.write(mapOf("dshPatches" to listOf(PhoneGuest.CALLER_PATCH))))
            PhoneGuest.writeFiles(root, "export const name = 'phone-skills-test';")
            val overlay = PhoneGuest.guestFile(root, PhoneGuest.PATCH).readText()
            assertEquals(PhoneGuest.PATCH_YAML + "        dshGoPhoneCaller: true\n" +
                "    - id: dsh-app-phone-skills\n      name: '" + PhoneGuest.SKILLS + "'\n" +
                PhoneGuest.DIAGNOSTICS_PRESET_YAML, overlay)
            assertTrue(overlay.indexOf("dshGoPhoneCaller: true") < overlay.indexOf("    - id: preset-dsh-go-diagnostics"))
            assertEquals(PhoneGuest.RELAY_JS, PhoneGuest.guestFile(root, PhoneGuest.RELAY).readText())
            assertEquals(PhoneGuest.DIAGNOSTICS_POLICY_JS, PhoneGuest.guestFile(root, PhoneGuest.DIAGNOSTICS_POLICY).readText())
            assertEquals("export const name = 'phone-skills-test';", PhoneGuest.guestFile(root, PhoneGuest.SKILLS).readText())
        } finally {
            root.deleteRecursively()
        }
    }

    @Test fun writeFilesSkipsUnchangedFilesAndPatchStripsProotDnsForRelay() {
        assertTrue(PhoneGuest.PATCH_YAML.contains("NODE_OPTIONS: !!js"))
        assertTrue(PhoneGuest.PATCH_YAML.contains("proot-dns.mjs"))
        val root = Files.createTempDirectory("phone-guest-unchanged").toFile()
        try {
            PhoneGuest.writeFiles(root, "export const v = 1;")
            val relay = PhoneGuest.guestFile(root, PhoneGuest.RELAY)
            val skills = PhoneGuest.guestFile(root, PhoneGuest.SKILLS)
            val sentinelTime = 1_700_000_000_000L
            assertTrue(relay.setLastModified(sentinelTime))
            assertTrue(skills.setLastModified(sentinelTime))

            // Identical content skips temp+rename, keeping mtime unchanged.
            PhoneGuest.writeFiles(root, "export const v = 1;")
            assertEquals(sentinelTime, relay.lastModified())
            assertEquals(sentinelTime, skills.lastModified())

            // Changed content updates only the modified file.
            PhoneGuest.writeFiles(root, "export const v = 2;")
            assertEquals(sentinelTime, relay.lastModified())
            assertEquals("export const v = 2;", skills.readText())
        } finally {
            root.deleteRecursively()
        }
    }

    @Test fun installedNativeRegistryReplacesExecutorWithoutEnablingCaller() {
        val root = Files.createTempDirectory("phone-native-registry").toFile()
        try {
            val registry = File(root, "opt/dsh/node_modules/@deepseek-ai/dsh-tool-registry-native/package.json")
            registry.parentFile.mkdirs()
            registry.writeText("""{"name":"@deepseek-ai/dsh-tool-registry-native","version":"0.3.0-alpha.1"}""")
            val legacy = File(root, "opt/dsh/node_modules/@deepseek-ai/dsh-tool-executor-native/package.json")
            legacy.parentFile.mkdirs()
            legacy.writeText("""{"name":"@deepseek-ai/dsh-tool-executor-native","version":"0.2.2-rc.1"}""")

            val overlay = PhoneGuest.patchYaml(root)
            assertEquals(listOf("@deepseek-ai/dsh-mcp-client", "@deepseek-ai/dsh-agent-preset",
                "/opt/dsh-app/phone/diagnostics-policy.mjs", "@deepseek-ai/dsh-tool-registry-native",
                "@deepseek-ai/dsh-persona"),
                Regex("name: '([^']+)'").findAll(overlay).map { it.groupValues[1] }.toList())
            assertFalse(overlay.contains("dshGoPhoneCaller: true"))
            assertFalse(overlay.contains("dsh-app-phone-skills"))
            assertTrue(overlay.contains("              complete: true\n"))
            assertTrue(overlay.contains("              includeRuntimeContext: false\n"))
        } finally {
            root.deleteRecursively()
        }
    }

    @Test fun diagnosticsFollowInstalledPackagesAcrossUpgradeAndRollback() {
        val root = Files.createTempDirectory("phone-diagnostics-upgrade").toFile()
        try {
            val info = File(root, "etc/dsh-app/runtime.json")
            info.parentFile.mkdirs()
            info.writeText("""{"dshVersion":"0.3.0-alpha.1"}""")
            PhoneGuest.writeFiles(root, "export const name = 'skills';")
            val overlay = PhoneGuest.guestFile(root, PhoneGuest.PATCH)
            val old = overlay.readText()
            assertTrue(old.contains("name: '@deepseek-ai/dsh-tool-executor-native'"))

            val registry = File(root, "opt/dsh/node_modules/@deepseek-ai/dsh-tool-registry-native/package.json")
            registry.parentFile.mkdirs()
            registry.writeText("""{"name":"@deepseek-ai/dsh-tool-registry-native","version":"0.3.0-alpha.1"}""")
            PhoneGuest.writeFiles(root, "export const name = 'skills';")
            assertTrue(overlay.readText().contains("name: '@deepseek-ai/dsh-tool-registry-native'"))
            assertFalse(overlay.readText().contains("dsh-tool-executor-native"))
            assertEquals(PhoneGuest.DIAGNOSTICS_POLICY_JS, PhoneGuest.guestFile(root, PhoneGuest.DIAGNOSTICS_POLICY).readText())

            assertTrue(registry.delete())
            PhoneGuest.writeFiles(root, "export const name = 'skills';")
            assertEquals(old, overlay.readText())
        } finally {
            root.deleteRecursively()
        }
    }

    @Test fun callerOptInAndNativeRegistrySelectionAreIndependent() {
        val root = Files.createTempDirectory("phone-caller-registry").toFile()
        try {
            val info = File(root, "etc/dsh-app/runtime.json")
            info.parentFile.mkdirs()
            info.writeText(Json.write(mapOf("dshPatches" to listOf(PhoneGuest.CALLER_PATCH))))
            val registry = File(root, "opt/dsh/node_modules/@deepseek-ai/dsh-tool-registry-native/package.json")
            registry.parentFile.mkdirs()
            registry.writeText("""{"name":"@deepseek-ai/dsh-tool-registry-native","version":"0.3.0-alpha.1"}""")
            val overlay = PhoneGuest.patchYaml(root)
            assertTrue(overlay.contains("        dshGoPhoneCaller: true\n"))
            assertTrue(overlay.contains("    - id: dsh-app-phone-skills\n"))
            assertTrue(overlay.contains("name: '@deepseek-ai/dsh-tool-registry-native'"))
            assertFalse(overlay.contains("dsh-tool-executor-native"))
        } finally {
            root.deleteRecursively()
        }
    }
}
