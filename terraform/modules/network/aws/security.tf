# CIS: the default security group must not allow any traffic. Anything that
# forgets to set a security group ends up isolated instead of wide open.
resource "aws_default_security_group" "this" {
  vpc_id = aws_vpc.this.id

  tags = merge(var.tags, {
    Name = "${var.cluster_name}-default-deny"
  })
}
