// tb_common.vh: shared self-checking helpers.
// Every testbench includes this file, so check and failure counts are per-run
// and the runner script adds them up across the suites.

integer checks   = 0;
integer failures = 0;

task chk(input cond, input [511:0] msg);
    begin
        checks = checks + 1;
        if (!cond) begin
            failures = failures + 1;
            $display("FAIL [%0t] %0s", $time, msg);
        end
    end
endtask

task chk_byte(input [7:0] got, input [7:0] exp, input [511:0] msg);
    begin
        checks = checks + 1;
        if (got !== exp) begin
            failures = failures + 1;
            $display("FAIL [%0t] %0s got=%02h exp=%02h", $time, msg, got, exp);
        end
    end
endtask

task report(input [511:0] name);
    begin
        $display("RESULT %0s %0d %0d", name, checks, failures);
        if (failures == 0) $display("TESTS PASSED");
        else               $display("TESTS FAILED");
    end
endtask
