# Both models stay resident. Only one worker processes a frame at a time.
root, rounds, graphs, full, slim, *images = ARGV
workers = []
logs = []

def advance(worker, log)
  worker.each_line do |line|
    return true if line == "ready\n"
    log.write(line)
  end
  false
end

begin
  [["baseline", full, "models"], ["candidate", slim, graphs]].each do |side, library, models|
    out = File.join(root, side)
    logs << File.open(File.join(out, "summary.log"), "w")
    command = [File.join(out, "runner"), library, rounds, out, models, *images]
    workers << IO.popen({"SNAPSHADE_STEP_WORKER" => "1"}, command, "r+")
    raise "Cannot warm up #{side}" unless advance(workers.last, logs.last)
  end
  count = images.size * Integer(rounds)
  count.times do |i|
    # AB then BA cancels a consistent first-run or second-run advantage.
    (i.even? ? [0, 1] : [1, 0]).each do |id|
      worker = workers[id]
      worker.write("\n")
      worker.flush
      more = advance(worker, logs[id])
      raise "Unexpected number of scans" unless more == (i + 1 < count)
    end
  end
  workers.each_with_index do |worker, id|
    worker.close
    raise "Worker failed" unless $?.success?
    logs[id].flush
    puts File.basename(File.dirname(logs[id].path)), File.read(logs[id].path)
  end
ensure
  workers.each { |worker| worker.close unless worker.closed? }
  logs.each(&:close)
end
