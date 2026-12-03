package io.github.ccch1mneyyy.dsh_app.phone.background

import io.github.ccch1mneyyy.dsh_app.phone.*
import io.github.ccch1mneyyy.dsh_app.phone.a11y.*
import java.nio.ByteBuffer
import java.security.MessageDigest
import org.junit.Assert.*
import org.junit.Test

class BackgroundCoordinateContextTest {
    private val viewport = VisualBounds(0,0,400,800)
    private val window = BackgroundVisualObservation.Window(1,0,0,400,800)
    private val geometry = ImageGeometry(0,0,1f,1f,400,800)
    private val scope = BackgroundCoordinateObservation.Scope(Any(),"owner",PhoneAppIdentity("example.app",10123))
    private data class Context(val digest: String, val native: BackgroundCoordinateContext)
    private fun nodes(): List<VisualNode> {
        fun node(parent: Int, type: String, bounds: VisualBounds, children: Int = 0,
                 text: String? = null, click: Boolean = false) = VisualNode(parent,type,bounds,true,true,click,click,
            children,false,false,false,false,false,text,null,null,null)
        return listOf(node(-1,"android.widget.FrameLayout",viewport,children=2),
            node(0,"android.widget.Button",VisualBounds(20,20,160,100),text="Details",click=true),
            node(0,"android.widget.TextView",VisualBounds(20,700,380,780),text="Queue 1"))
    }
    private fun context(nodes: List<VisualNode>): Context {
        val whole = MessageDigest.getInstance("SHA-256")
        fun Boolean.bit() = if(this) 1 else 0
        val facts = nodes.map { n ->
            val b=n.bounds
            val metadata=intArrayOf(n.parentIndex,n.actionClick.bit(),0,n.rawChildCount,b.left,b.top,b.right,b.bottom,
                0,n.visible.bit(),n.enabled.bit(),n.clickable.bit(),n.longClickable.bit(),n.editable.bit(),
                n.scrollable.bit(),n.password.bit(),0,n.checkable.bit(),0,0,0)
            BackgroundCoordinateContext.record(whole,listOf(n.text,n.description,n.hint,n.viewId,n.className,"example.app"),metadata,n)
        }
        val eligible=VisualTargets.eligible(nodes,viewport,true)
        whole.update(ByteBuffer.allocate(4).putInt(eligible.size).array())
        eligible.forEach { whole.update(ByteBuffer.allocate(4).putInt(it).array()) }
        return Context(whole.digest().joinToString("") { "%02x".format(it) },BackgroundCoordinateContext(facts,eligible))
    }
    private fun changed(nodes: List<VisualNode>, index: Int, edit: (VisualNode)->VisualNode) =
        nodes.mapIndexed { i,n -> if(i==index) edit(n) else n }
    private fun receipt(before: Context) = checkNotNull(BackgroundCoordinateObservation.create("nonce",scope,window,before.digest,
        ImageObservation(geometry,1000,VisualFrame.capture(400,800) { _,row -> row.fill(0) }),true,false,1000,before.native))
    private fun matches(before: Context, after: Context, gesture: String = "tap", x: Int = 80, y: Int = 60) =
        receipt(before).matches(scope,window,after.digest,geometry,1001,BackgroundCoordinateRequest("nonce",gesture,x,y),after.native)

    @Test fun onlyTheFarOrdinaryTextOrDescriptionMayChange() {
        val nodes=nodes();val before=context(nodes)
        for(after in listOf(context(changed(nodes,2) {it.copy(text="Queue 2")}),
            context(changed(nodes,2) {it.copy(description="Updated queue")}))) {
            assertNotEquals(before.digest,after.digest)
            assertTrue(matches(before,after))
        }
    }

    @Test fun unchangedWholeContextNeedsNoNewNativeEvidence() {
        val before=context(nodes());val observed=receipt(before)
        assertTrue(observed.matches(scope,window,before.digest,geometry,1001))
        assertTrue(observed.matches(scope,window,before.digest,geometry,1001,
            BackgroundCoordinateRequest("nonce","tap",300,400)))
    }

    @Test fun unknownPointLongAndSwipeCannotUseLocalMatching() {
        val nodes=nodes();val before=context(nodes);val after=context(changed(nodes,2) {it.copy(text="Queue 2")})
        assertFalse(matches(before,after,x=300,y=400))
        assertFalse(matches(before,after,gesture="long"))
        assertFalse(matches(before,after,gesture="swipe"))
    }

    @Test fun targetAndAncestorsKeepCompleteContentIdentity() {
        val nodes=nodes();val before=context(nodes)
        for(index in listOf(0,1)) for(after in listOf(context(changed(nodes,index) {it.copy(text="Other details")}),
            context(changed(nodes,index) {it.copy(description="More details")}))) assertFalse(matches(before,after))
        val collision=context(changed(nodes,1) {it.copy(text="Aa")})
        assertFalse(matches(collision,context(changed(nodes,1) {it.copy(text="BB")})))
        assertFalse(matches(before,context(changed(nodes,1) {it.copy(description="")})))
    }

    @Test fun changedStructureAndFixedFieldsNeverBorrowTheSameArrayIndex() {
        val nodes=nodes();val before=context(nodes)
        val edits=listOf<(VisualNode)->VisualNode>(
            {it.copy(hint="Updated")}, {it.copy(viewId="example.app:id/status")},
            {it.copy(className="custom.Status")}, {it.copy(enabled=false)}, {it.copy(actionClick=true)},
            {it.copy(bounds=VisualBounds(30,700,390,780))}, {it.copy(parentIndex=1)}, {it.copy(rawChildCount=1)})
        for(edit in edits) assertFalse(matches(before,context(changed(nodes,2,edit))))
        assertFalse(matches(before,context(nodes.take(2))))
        assertFalse(matches(before,context(listOf(nodes[0],nodes[2],nodes[1]))))
    }

    @Test fun remoteRiskAndUnknownLongTailsDoNotBecomeSafePrefixes() {
        val nodes=nodes();val before=context(nodes)
        for(word in listOf("支付","删除","password","verification code","A".repeat(5000)+"支付")) {
            assertFalse(matches(before,context(changed(nodes,2) {it.copy(text=word)})))
            assertFalse(matches(before,context(changed(nodes,2) {it.copy(description=word)})))
        }
        val longBefore=context(changed(nodes,2) {it.copy(text="A".repeat(5000)+"a")})
        val longAfter=context(changed(nodes,2) {it.copy(text="A".repeat(5000)+"b")})
        assertNotEquals(longBefore.digest,longAfter.digest)
        assertFalse(matches(longBefore,longAfter))
        assertFalse(matches(context(changed(nodes,2) {it.copy(text="Delete")} ),before))
    }

    @Test fun overlappingOrUnknownNativeNodesCannotBeIgnored() {
        val nodes=nodes();val before=context(nodes)
        for(bounds in listOf(VisualBounds(30,30,140,80),VisualBounds(0,0,0,0),
            VisualBounds(Int.MAX_VALUE,700,Int.MIN_VALUE,780)))
            assertFalse(matches(before,context(changed(nodes,2) {it.copy(bounds=bounds)})))
        for(original in listOf(changed(nodes,2) {it.copy(clickable=true)},changed(nodes,2) {it.copy(actionClick=true)},
            changed(nodes,2) {it.copy(className="custom.Status")})) {
            assertFalse(matches(context(original),context(changed(original,2) {it.copy(text="Queue 2")})))
        }
    }

    @Test fun localMatchCannotBypassScopeWindowGeometryOrLifetime() {
        val nodes=nodes();val before=context(nodes);val after=context(changed(nodes,2) {it.copy(text="Queue 2")})
        val observed=receipt(before);val action=BackgroundCoordinateRequest("nonce","tap",80,60)
        for(current in listOf(scope.copy(display=Any()),scope.copy(owner="other"),
            scope.copy(target=PhoneAppIdentity("example.app",10124)),scope.copy(target=PhoneAppIdentity("other.app",10123))))
            assertFalse(observed.matches(current,window,after.digest,geometry,1001,action,after.native))
        assertFalse(observed.matches(scope,window.copy(id=2),after.digest,geometry,1001,action,after.native))
        assertFalse(observed.matches(scope,window,after.digest,geometry.copy(width=800),1001,action,after.native))
        assertFalse(observed.matches(scope,window,after.digest,geometry,31_001,action,after.native))
    }
}
