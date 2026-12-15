/// The late-supplier issues' SOP, as an SCO issue-analysis business process: one for each
/// supplier Packline asks Sam to call (DO-...-call-SUP-...) and for the overdue shipments to
/// chase (DO-...-chase). SCO's Run Issue Analysis job sends it the issue (processName
/// Packline.LateSupplierSOP, see Packline.Workflow), and it writes the analysis SCO keeps on
/// the issue: why, the risk, a recommendation and three options (packline.sop.supplier_sop).
/// The Issues page shows them under the issue.
Class Packline.LateSupplierSOP Extends Ens.BusinessProcessBPL
{

XData BPL [ XMLNamespace = "http://www.intersystems.com/bpl" ]
{
<process language='objectscript' request='SC.Core.BP.Message.IssueAnalysisRequest' response='Ens.Response' contextsuperclass='SC.Core.BP.IssueContext'>
<sequence>
<assign name="Issue" property="context.issueId" value="request.issueId" action="set"/>
<assign name="Analysis" property="context.analysis" value="##class(SC.Core.Data.Internal.IssueAnalysis).%OpenId(request.issueAnalysisId)" action="set"/>
<code name="SOP"><![CDATA[ $$$ThrowOnError(##class(Packline.Workflow).Fill(context, "supplier")) ]]></code>
<code name="Save"><![CDATA[ $$$ThrowOnError(context.saveWorkflowAnalysisToIssue()) ]]></code>
</sequence>
</process>
}

}
