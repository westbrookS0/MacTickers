import Foundation

@main
struct TestGPURank {
    static func main() throws {
        var window = GPURankWindow()
        func push(_ t: Int64, _ span: Double, _ rows: [(Int,String,Double)]) -> GPURank {
            window.append(GPUProcessFrame(seconds:span,rows:rows.map {
                GPUProcessRow(pid:$0.0,name:$0.1,milliseconds:$0.2)
            }),at:t)!
        }
        precondition(window.append(nil, at:1) == nil)
        let first = push(2,0.5,[(1,"程序",25),(2,"WindowServer",75)])
        precondition(first.rows.first!.pid == 2 && first.rows.first!.rate == 150)
        let next = push(3,1.5,[(1,"程序",275),(2,"WindowServer",25)])
        precondition(next.rows[0].rate == 150 && next.rows[1].rate == 50 && next.seconds == 2)
        let third = push(4,1,[(7,"script <a>",300)])
        precondition(third.rows[0].pid == 1 && third.rows[1].pid == 7 && third.rows[1].rate == 100)
        let slid = push(5,0.5,[(3,"脚本",0.0003)])
        precondition(slid.rows[0].pid == 7 && slid.rows[1].rate == 91.666667 && slid.rows[3].rate == 0.0001)
        let roundTrip = GPURank.decoded(slid.encoded()!)!
        precondition(roundTrip.rows[0].name == "script <a>" && roundTrip.rows[3].name == "脚本")
        precondition(JSONSerialization.isValidJSONObject(roundTrip.json))
        precondition(GPURank.decoded(Data([0,1])) == nil)
        precondition(push(7,1,[]).rows.isEmpty)
        precondition(push(8,1,[(1,"A",5),(2,"A",5),(3,"C",.nan)]).rows.count == 2)
        precondition(window.append(nil,at:9) == nil)
        precondition(push(10,1,[(7,"B",25)]).rows[0].rate == 25)
        precondition(push(3,1,[]).rows.isEmpty)
        let task=PythonTask(script:"train.py",project:"Vision",kind:"script",groupID:"group-a",projectID:"project-a")
        let job=GPUProcessFrame(seconds:1,rows:[GPUProcessRow(pid:42,name:"python3.11",milliseconds:600)])
        let annotated=window.append(job,at:20,tasks:[42:task])!
        precondition(GPURank.decoded(annotated.encoded()!)!.rows.first!.task==task)
        let prior=GPURank.decoded(Data(#"{"seconds":3,"rows":[[42,"python3.11",0.1]]}"#.utf8))!
        precondition(prior.rows.first!.task==nil && prior.rows.first!.values.count==3)
        let old=GPURank.decoded(Data(#"{"seconds":3,"rows":[[42,"python3.11",0.1,{"script":"train.py","project":"Vision","kind":"script"}]]}"#.utf8))!
        precondition(old.rows.first!.task==PythonTask(script:"train.py",project:"Vision",kind:"script"))
        let v16=GPURank.decoded(Data(#"{"seconds":3,"rows":[[42,"python3.11",0.1,{"script":"train.py","project":"Vision","kind":"script","groupID":"group-a"}]]}"#.utf8))!
        precondition(v16.rows.first!.task==PythonTask(script:"train.py",project:"Vision",kind:"script",groupID:"group-a"))
        precondition((annotated.rows.first!.values[3] as! [String:Any])["groupID"] as? String=="group-a")
        precondition((annotated.rows.first!.values[3] as! [String:Any])["projectID"] as? String=="project-a")
        let retained=window.append(GPUProcessFrame(seconds:1,rows:[]),at:21)!
        precondition(retained.rows.first!.task==task)
        print("GPU ranking passed: weighted intervals, sorting, ties, clock changes, idle, missing data, local replay")
    }
}
