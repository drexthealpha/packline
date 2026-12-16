/// The late-supplier issues' SOP, as an SCO issue-analysis business process: one for each
/// supplier Packline asks Sam to call (DO-...-call-SUP-...) and for the overdue shipments to
/// chase (DO-...-chase). SCO's Run Issue Analysis job sends it the issue (processName
/// Packline.LateSupplierSOP, see Packline.Workflow). The decisions are steps of the process,
/// visible in SCO's process editor and each run's trace: a chase or a call, and how urgent.
/// Packline.Workflow.Fill then writes the words for that path (packline.sop.supplier_sop:
/// why, the risk, a recommendation, three options) into the analysis SCO keeps on the issue.
/// The Issues page shows them under the issue. Then the run asks Sam to choose an option, as an
/// IRIS Workflow task to Packline.Sam, and waits for SCO's completeissueworkflow (Sam's Done,
/// Packline.Actions.Done); the call line closing on its own (a logged call, SCO's closeissue)
/// cancels the task.
Class Packline.LateSupplierSOP Extends Ens.BusinessProcessBPL
{

XData BPL [ XMLNamespace = "http://www.intersystems.com/bpl" ]
{
<process language='objectscript' request='SC.Core.BP.Message.IssueAnalysisRequest' response='Ens.Response' contextsuperclass='SC.Core.BP.IssueContext'>
<context>
<property name='path' type='%String' instantiate='0'/>
<property name='choice' type='%String' instantiate='0'/>
</context>
<sequence>
<assign name="Issue" property="context.issueId" value="request.issueId" action="set"/>
<assign name="Analysis" property="context.analysis" value="##class(SC.Core.Data.Internal.IssueAnalysis).%OpenId(request.issueAnalysisId)" action="set"/>
<if name="Overdue shipments to chase, or a supplier to call?" condition='$piece(context.issue.uid, "-", *) = "chase"'>
<true>
<assign name="Chase: ask each supplier for a date and tracking" property="context.path" value='"chase"' action="set"/>
</true>
<false>
<assign name="Call: get a date for each order" property="context.path" value='"call"' action="set"/>
</false>
</if>
<if name="High severity?" condition="context.issue.severity = 1">
<true>
<assign name="Urgent" property="context.analysis.urgency" value="1" action="set"/>
</true>
<false>
<assign name="Not urgent" property="context.analysis.urgency" value="2" action="set"/>
</false>
</if>
<code name="Write the words and options for that path"><![CDATA[ $$$ThrowOnError(##class(Packline.Workflow).Fill(context, "supplier", context.path)) ]]></code>
<code name="Save"><![CDATA[ $$$ThrowOnError(context.saveWorkflowAnalysisToIssue()) ]]></code>
<call name="Ask Sam to choose an option" target="Packline.Sam" async="1">
<request type="EnsLib.Workflow.TaskRequest">
<assign property="callrequest.%Subject" value="##class(Packline.Workflow).TaskSubject(context)" action="set"/>
<assign property="callrequest.%Message" value="##class(Packline.Workflow).TaskMessage(context)" action="set"/>
<assign property="callrequest.%Actions" value="##class(Packline.Workflow).TaskActions(context)" action="set"/>
</request>
<response type="EnsLib.Workflow.TaskResponse">
<assign property="context.choice" value="callresponse.%Action" action="set"/>
</response>
</call>
<sync name="Wait for Sam's choice" calls="Ask Sam to choose an option" type="all"/>
<code name="Record Sam's choice"><![CDATA[ $$$ThrowOnError(##class(Packline.Workflow).Chosen(context, context.choice)) ]]></code>
</sequence>
</process>
}

Storage Default
{
<Type>%Storage.Persistent</Type>
}

}
