/// The damp-air issue's SOP, as an SCO issue-analysis business process. SCO runs it when
/// a damp-air issue is raised (POST /api/SC/scbi/v1/runissueanalysis/:uid with processName
/// Packline.DampAirSOP, see Packline.Workflow): SCO's Run Issue Analysis job sends it the
/// issue. The decisions are steps of the process, visible in SCO's process editor and each
/// run's trace: whether a zone's own readings or the forecast found the damp spell, and how
/// urgent it is. Packline.Workflow.Fill then writes the analysis for that path (root cause,
/// impact, recommendation and the options to act on, packline.weather.damp_sop) through SCO's
/// IssueContext. SCO's issue API returns it as the issue's latestAnalysis; the Issues page
/// shows it. Then the run asks Sam to choose an option, as an IRIS Workflow task to the
/// production item Packline.Sam, and waits: SCO links the task to the analysis (status
/// "workflow"), and Sam's Done in Packline sends his choice to SCO's completeissueworkflow,
/// which completes the task, so the run resumes and ends (Packline.Actions.Done). Closing the
/// issue another way (SCO's closeissue, or SCO's KPI when the spell has passed) cancels the task.
Class Packline.DampAirSOP Extends Ens.BusinessProcessBPL
{

XData BPL [ XMLNamespace = "http://www.intersystems.com/bpl" ]
{
<process language='objectscript' request='SC.Core.BP.Message.IssueAnalysisRequest' response='Ens.Response' contextsuperclass='SC.Core.BP.IssueContext'>
<context>
<property name='path' type='%String' instantiate='0'/>
<property name='zone' type='%String' instantiate='0'/>
<property name='choice' type='%String' instantiate='0'/>
</context>
<sequence>
<assign name="Issue" property="context.issueId" value="request.issueId" action="set"/>
<assign name="Analysis" property="context.analysis" value="##class(SC.Core.Data.Internal.IssueAnalysis).%OpenId(request.issueAnalysisId)" action="set"/>
<assign name="Zone of the spell" property="context.zone" value="##class(Packline.Workflow).Zone(context.issue)" action="set"/>
<if name="Found by a zone's own readings, or by the forecast?" condition='(context.zone &apos;= "") &amp;&amp; (context.zone &apos;= "ALL")'>
<true>
<assign name="Zone: check the stock put away in that zone" property="context.path" value='"zone"' action="set"/>
</true>
<false>
<assign name="Forecast: keep the doors shut and cover the stock" property="context.path" value='"forecast"' action="set"/>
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
<code name="Write the words and options for that path"><![CDATA[ $$$ThrowOnError(##class(Packline.Workflow).Fill(context, "damp", context.path)) ]]></code>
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
