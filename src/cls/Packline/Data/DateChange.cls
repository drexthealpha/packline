/// One date a supplier call wrote into SCO (Packline.SCO.Redate), kept so it can be put back:
/// which record and field, the value before and after, who wrote it and when, and, once put
/// back (Packline.SCO.UndoDate), who did that and when. Rows are never deleted: the table is
/// the audit trail of every date Packline changed in SCO (SQL: Packline_Data.DateChange).
Class Packline.Data.DateChange Extends %Persistent
{

/// The supplier the call was with (SUP-0005).
Property supplierId As %String(MAXLEN = 64);

/// PurchaseOrder or SupplyShipment.
Property objectName As %String(MAXLEN = 32);

/// The record's full uid in SC_Data.
Property recordUid As %String(MAXLEN = 128);

/// committedDeliveryDate or updatedEta.
Property field As %String(MAXLEN = 64);

/// The value before the call, as SCO's data API gave it ("" when it had none).
Property oldValue As %String(MAXLEN = 64);

/// The date written, 2026-12-17.
Property newValue As %String(MAXLEN = 64);

Property changedBy As %String(MAXLEN = 128);

Property changedAt As %TimeStamp;

Property undoneBy As %String(MAXLEN = 128);

Property undoneAt As %TimeStamp;

Index RecordIdx On recordUid;

/// A row for a date just written; returns its id ("" if it could not be saved).
ClassMethod Note(supplierId As %String, objectName As %String, uid As %String, field As %String, before As %String, after As %String) As %String
{
    set r = ..%New()
    set r.supplierId = supplierId, r.objectName = objectName, r.recordUid = uid, r.field = field
    set r.oldValue = before, r.newValue = after, r.changedBy = $username, r.changedAt = $zdatetime($ztimestamp, 3)
    quit:$$$ISERR(r.%Save()) ""
    quit r.%Id()
}

/// The latest change still in force for a record ("" when none): the one an Undo puts back.
ClassMethod Latest(uid As %String) As %String
{
    &sql(SELECT TOP 1 ID INTO :id FROM Packline_Data.DateChange WHERE recordUid = :uid AND undoneAt IS NULL ORDER BY ID DESC)
    quit $select(SQLCODE: "", 1: id)
}

Storage Default
{
<Data name="DateChangeDefaultData">
<Value name="1">
<Value>%%CLASSNAME</Value>
</Value>
<Value name="2">
<Value>supplierId</Value>
</Value>
<Value name="3">
<Value>objectName</Value>
</Value>
<Value name="4">
<Value>recordUid</Value>
</Value>
<Value name="5">
<Value>field</Value>
</Value>
<Value name="6">
<Value>oldValue</Value>
</Value>
<Value name="7">
<Value>newValue</Value>
</Value>
<Value name="8">
<Value>changedBy</Value>
</Value>
<Value name="9">
<Value>changedAt</Value>
</Value>
<Value name="10">
<Value>undoneBy</Value>
</Value>
<Value name="11">
<Value>undoneAt</Value>
</Value>
</Data>
<DataLocation>^Packline.Data.DateChangeD</DataLocation>
<DefaultData>DateChangeDefaultData</DefaultData>
<IdLocation>^Packline.Data.DateChangeD</IdLocation>
<IndexLocation>^Packline.Data.DateChangeI</IndexLocation>
<StreamLocation>^Packline.Data.DateChangeS</StreamLocation>
<Type>%Storage.Persistent</Type>
}

}
