# Creating a custom object with two attributes of the same name answers "the object already exists"

**Product:** InterSystems Supply Chain Orchestrator Community Edition 2026.1-1.7.3.

**What happens:** `POST /api/SC/scmodel/v1/objects` with two attributes named `qty` answers
HTTP 400 `"Failed to create object ReproDup1797761160 as the object already exists."`. No
object of that name exists: `GET /api/SC/scmodel/v1/objects/ReproDup1797761160` answers 404
before and after the call. The message sends the caller looking for a clash that is not there;
the real fault, the repeated attribute name, is not named.

**Expected:** HTTP 400 naming the duplicate attribute, such as `"Attribute qty is defined more
than once"`.

**Steps to reproduce** (`repro.sh` in this folder does them; it creates nothing):
1. Install Packline (`./setup.sh`), or start any SCO instance.
2. GET `/api/SC/scmodel/v1/objects/<a new name>`: 404.
3. POST `/api/SC/scmodel/v1/objects` with that name and the attributes
   `{"name":"qty","dataType":"Integer",...}` and `{"name":"qty","dataType":"String",...}`.
4. GET the name again: 404.

**Result, 20 Dec 2026:** step 3 answers 400 "Failed to create object ... as the object already
exists."; steps 2 and 4 answer 404 "Object [...] not found.". The same object with one `qty`
attribute is created with HTTP 200.
