   • When you create an example resource, you receive the following:
	 • Property A is preserved at rest
	 • Property B in transit between endpoints is preserved
	 • All copies inherit property A
	 • All resources derived from a copy

 • The behavior is handled transparently (no manual action required)
 • Behavior has minimal impact on latency
 • Resource leverages keys from a neutral provider (NEU-256)
 • Copying a non-marked snapshot allows marking
 • Snapshots of marked resources are marked

## Procedure: convert an unmarked [[Resource]] item

 • Create a snapshot of the resource
 • Mark the snapshot (using copy)
 • Create a new resource from the snapshot (the new resource will also be marked)
 • Now you can attach the marked resource to the original target
 

##Resource #marking #processing #storage #safety #snapshot #latency #provider #NEU-256 #copy #item #data #rest #transit #transparent #minimal-impact
