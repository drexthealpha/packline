/// The damp-air issue's SOP, as an SCO issue-analysis business process. SCO runs it when
/// Packline raises a damp-air issue (POST /api/SC/scbi/v1/runissueanalysis/:uid with
/// processName Packline.DampAirSOP, see Packline.Workflow): SCO's Run Issue Analysis job
/// sends it the issue, and it writes the analysis SCO keeps on the issue (root cause,
/// impact, recommendation, and the options to act on), through SCO's IssueContext.
/// SCO's issue API then returns it as the issue's latestAnalysis; the Issues page shows it.
Class Packline.DampAirSOP Extends Ens.BusinessProcessBPL
{

XData BPL [ XMLNamespace = "http://www.intersystems.com/bpl" ]
{
<process language='objectscript' request='SC.Core.BP.Message.IssueAnalysisRequest' response='Ens.Response' contextsuperclass='SC.Core.BP.IssueContext'>
<sequence>
<assign name="Issue" property="context.issueId" value="request.issueId" action="set"/>
<assign name="Analysis" property="context.analysis" value="##class(SC.Core.Data.Internal.IssueAnalysis).%OpenId(request.issueAnalysisId)" action="set"/>
<code name="SOP"><![CDATA[ $$$ThrowOnError(##class(Packline.Workflow).Fill(context)) ]]></code>
<code name="Save"><![CDATA[ $$$ThrowOnError(context.saveWorkflowAnalysisToIssue()) ]]></code>
</sequence>
</process>
}

}
