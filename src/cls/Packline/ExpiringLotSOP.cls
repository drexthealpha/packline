/// The expiring-lot issues' SOP, as an SCO issue-analysis business process: one for each lot
/// issue SCO's KPIs raise (StockExpiringRate: can't reach stores in time; StockPackFirst: pick
/// it first). SCO's Run Issue Analysis job sends it the issue (POST
/// /api/SC/scbi/v1/runissueanalysis/:uid with processName Packline.ExpiringLotSOP, see
/// Packline.Workflow). The decisions are steps of the process itself, so they show in SCO's
/// process editor and in each run's trace: which KPI raised the issue, how many days the lot
/// has left, and how urgent that makes it. Packline.Workflow.Fill then writes the words for
/// the path taken (packline.sop.lot_sop: why, the risk, a recommendation, three options) into
/// the analysis SCO keeps on the issue; the Issues page shows them under the issue. It asks
/// Sam no question: SCO's own KPI task opens and closes these issues as lots move between
/// bands, and the plan's mark-down card closes them many at a time, so a task waiting on each
/// of 64 lots would only be cancelled again (the damp-air and supplier SOPs do wait for Sam).
Class Packline.ExpiringLotSOP Extends Ens.BusinessProcessBPL
{

XData BPL [ XMLNamespace = "http://www.intersystems.com/bpl" ]
{
<process language='objectscript' request='SC.Core.BP.Message.IssueAnalysisRequest' response='Ens.Response' contextsuperclass='SC.Core.BP.IssueContext'>
<context>
<property name='path' type='%String' instantiate='0'/>
<property name='daysLeft' type='%String' instantiate='0'/>
</context>
<sequence>
<assign name="Issue" property="context.issueId" value="request.issueId" action="set"/>
<assign name="Analysis" property="context.analysis" value="##class(SC.Core.Data.Internal.IssueAnalysis).%OpenId(request.issueAnalysisId)" action="set"/>
<assign name="Days the lot has left" property="context.daysLeft" value="##class(Packline.Workflow).DaysLeft(context.issue)" action="set"/>
<switch name="What to do with the lot?">
<case name="Raised by StockPackFirst: it can still ship, so pick it first" condition='context.issue.triggerObjectId = "StockPackFirst"'>
<assign name="Pick it first" property="context.path" value='"packFirst"' action="set"/>
</case>
<case name="7 days or fewer left: mark it down this week" condition='(context.daysLeft &apos;= "") &amp;&amp; (context.daysLeft &lt;= ##class(Packline.Workflow).#MARKDOWNDAYS)'>
<assign name="Mark down this week" property="context.path" value='"markDownNow"' action="set"/>
</case>
<default name="More days left: mark it down before it expires">
<assign name="Mark down before expiry" property="context.path" value='"markDown"' action="set"/>
</default>
</switch>
<if name="High severity?" condition="context.issue.severity = 1">
<true>
<assign name="Urgent" property="context.analysis.urgency" value="1" action="set"/>
</true>
<false>
<assign name="Not urgent" property="context.analysis.urgency" value="2" action="set"/>
</false>
</if>
<code name="Write the words and options for that path"><![CDATA[ $$$ThrowOnError(##class(Packline.Workflow).Fill(context, "lot", context.path)) ]]></code>
<code name="Save"><![CDATA[ $$$ThrowOnError(context.saveWorkflowAnalysisToIssue()) ]]></code>
</sequence>
</process>
}

Storage Default
{
<Type>%Storage.Persistent</Type>
}

}
