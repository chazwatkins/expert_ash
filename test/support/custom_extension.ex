defmodule ExpertAsh.CustomExtension do
  defmodule Rule do
    defstruct [:name, :enabled?, :__spark_metadata__]
  end

  @rule %Spark.Dsl.Entity{
    name: :rule,
    target: Rule,
    args: [:name],
    schema: [name: [type: :atom], enabled?: [type: :boolean, doc: "Enable the rule."]]
  }

  use Spark.Dsl.Extension,
    module_prefix: ExpertAsh.CustomMacros,
    sections: [
      %Spark.Dsl.Section{
        name: :audit,
        sections: [%Spark.Dsl.Section{name: :rules, entities: [@rule]}]
      }
    ],
    dsl_patches: [
      %Spark.Dsl.Patch.AddEntity{
        section_path: [:attributes],
        entity: %{
          @rule
          | name: :custom_attribute,
            target: Ash.Resource.Attribute,
            auto_set_fields: [type: Ash.Type.String, select_by_default?: true],
            schema: [name: [type: :atom]]
        }
      }
    ]
end

defmodule ExpertAsh.Audited do
  use Ash.Resource, domain: nil, extensions: [ExpertAsh.CustomExtension]

  attributes do
    uuid_primary_key(:id)
    custom_attribute(:label)
  end

  audit do
    rules do
      rule(:log, enabled?: true)
    end
  end
end
