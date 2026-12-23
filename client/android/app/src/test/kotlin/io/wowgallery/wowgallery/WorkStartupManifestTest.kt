package io.wowgallery.wowgallery

import org.junit.Assert.*
import org.junit.Test
import java.io.File
import javax.xml.parsers.DocumentBuilderFactory

class WorkStartupManifestTest {
    @Test fun androidStartupCannotInitializeWorkBeforeCredentialStorageIsAvailable() {
        val document = DocumentBuilderFactory.newInstance().apply {
            isNamespaceAware = true
        }.newDocumentBuilder().parse(File("src/main/AndroidManifest.xml"))
        val android = "http://schemas.android.com/apk/res/android"
        val tools = "http://schemas.android.com/tools"
        val nodes = document.getElementsByTagName("meta-data")
        val records = (0 until nodes.length).map { nodes.item(it) as org.w3c.dom.Element }
        val removed = records.filter {
            it.getAttributeNS(android, "name") == "androidx.work.WorkManagerInitializer" &&
                it.getAttributeNS(tools, "node") == "remove" &&
                it.parentNode.attributes.getNamedItemNS(android, "name")?.nodeValue ==
                    "androidx.startup.InitializationProvider"
        }
        assertEquals("Remove only WorkManager's eager AndroidX initializer", 1, removed.size)
        val app = document.getElementsByTagName("application").item(0)
        assertEquals(".WowGalleryApplication", app.attributes.getNamedItemNS(android, "name").nodeValue)
    }
}
